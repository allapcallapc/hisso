// Runs the real Worker (via `wrangler dev`) against a real local D1
// database and exercises the HTTP API end-to-end - the same checks that
// were manually verified with curl during development, now automated.
//
// This deliberately does NOT use @cloudflare/vitest-pool-workers: the
// version available at the time this was written (0.22.0) has a
// meaningfully different config API than the widely-circulated examples
// (`defineWorkersConfig`/the `/config` subpath don't exist in this
// version's package exports - confirmed by inspecting the installed
// package directly), and the migration path for that API was still
// visibly in flux upstream. Spawning the actual `wrangler dev` process and
// hitting it over HTTP is slower to start but depends on nothing but the
// same two `wrangler` commands a human runs locally (see
// package.json's `dev`/`migrate:local` scripts) - much more stable ground
// to test against.
import { execFileSync } from "node:child_process";
import { spawn, type ChildProcess } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { afterAll, beforeAll, describe, expect, test } from "vitest";

const BACKEND_DIR = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  "..",
);
const PORT = 28787;
const BASE_URL = `http://127.0.0.1:${PORT}`;
const PASSPHRASE = "test-passphrase";

let persistDir: string;
let worker: ChildProcess;

function authHeaders(): Record<string, string> {
  return {
    Authorization: `Bearer ${PASSPHRASE}`,
    "Content-Type": "application/json",
  };
}

interface Item {
  id: number;
  kind: "handle" | "plate" | "dumbbell";
  name: string;
  weight: number;
  count: number;
  fits: number[];
}

interface Workout {
  id: number;
  name: string;
  position: number;
  link: string;
  rotation: string;
  exercises: { id: number; name: string; holding: string; equipmentId: number | null; garminCount: number }[];
}

interface LoggedSet {
  setNumber: number;
  load: number;
  status: string;
  equipmentId: number | null;
  holding: string | null;
  pieces: number[] | null;
}

interface Plan {
  workout: { id: number; name: string };
  exercises: {
    name: string;
    suggestion: { load: number; garmin: number; holding: string; handleId: number | null; pieces: number[] | null };
    last: { sets: LoggedSet[] } | null;
  }[];
  equipment: Item[];
}

async function call<T>(method: string, path: string, body?: unknown): Promise<{ status: number; data: T }> {
  const res = await fetch(`${BASE_URL}${path}`, {
    method,
    headers: authHeaders(),
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, data: (text ? JSON.parse(text) : null) as T };
}

async function json<T>(res: Response): Promise<T> {
  return (await res.json()) as T;
}

async function waitUntilReady(timeoutMs = 20_000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const res = await fetch(`${BASE_URL}/health`, {
        headers: authHeaders(),
      });
      if (res.status === 200) return;
    } catch {
      // Not listening yet - keep polling.
    }
    await new Promise((resolve) => setTimeout(resolve, 300));
  }
  throw new Error("wrangler dev did not become ready in time");
}

beforeAll(async () => {
  persistDir = mkdtempSync(path.join(tmpdir(), "hisso-backend-test-"));

  execFileSync(
    "npx",
    [
      "wrangler",
      "d1",
      "migrations",
      "apply",
      "DB",
      "--local",
      "--persist-to",
      persistDir,
    ],
    { cwd: BACKEND_DIR, stdio: "pipe" },
  );

  // `detached: true` puts the process in its own group so the cleanup
  // below can kill it *and* the workerd child it spawns - plain
  // `worker.kill()` only signals the immediate `npx` process and reliably
  // leaves workerd running in the background.
  worker = spawn(
    "npx",
    [
      "wrangler",
      "dev",
      "--port",
      String(PORT),
      "--persist-to",
      persistDir,
      "--var",
      `API_PASSPHRASE:${PASSPHRASE}`,
    ],
    { cwd: BACKEND_DIR, stdio: "ignore", detached: true },
  );

  await waitUntilReady();
}, 30_000);

afterAll(() => {
  if (worker?.pid) {
    try {
      process.kill(-worker.pid, "SIGKILL");
    } catch {
      // Already gone, or the group kill isn't supported here - fall back
      // to signalling just the process we have a handle on.
      worker.kill("SIGKILL");
    }
  }
  try {
    rmSync(persistDir, { recursive: true, force: true });
  } catch {
    // Best-effort cleanup - not worth failing the suite over.
  }
});

describe("auth", () => {
  test("rejects requests with no Authorization header", async () => {
    const res = await fetch(`${BASE_URL}/health`);
    expect(res.status).toBe(401);
  });

  test("rejects a wrong passphrase", async () => {
    const res = await fetch(`${BASE_URL}/health`, {
      headers: { Authorization: "Bearer wrong" },
    });
    expect(res.status).toBe(401);
  });

  test("accepts the right passphrase", async () => {
    const res = await fetch(`${BASE_URL}/health`, { headers: authHeaders() });
    expect(res.status).toBe(200);
    expect(await json<{ ok: boolean }>(res)).toEqual({ ok: true });
  });
});

describe("equipment", () => {
  test("creates, lists, updates and deletes", async () => {
    const created = await call<Item>("POST", "/equipment", { kind: "handle", name: "Test bar", weight: 28 });
    expect(created.status).toBe(201);
    expect(created.data).toMatchObject({ kind: "handle", name: "Test bar", weight: 28, count: 1, fits: [] });

    const list = await call<Item[]>("GET", "/equipment");
    expect(list.data.map((e) => e.name)).toContain("Test bar");

    const updated = await call<Item>("PUT", `/equipment/${created.data.id}`, {
      kind: "handle",
      name: "Test bar",
      weight: 45,
      count: 2,
    });
    expect(updated.status).toBe(200);
    expect(updated.data).toMatchObject({ weight: 45, count: 2 });

    expect((await call("DELETE", `/equipment/${created.data.id}`)).status).toBe(204);
    expect((await call("DELETE", `/equipment/${created.data.id}`)).status).toBe(404);
  });

  test("plates and dumbbells go by weight; a plate can fit only some handles", async () => {
    const plate = await call<Item>("POST", "/equipment", { kind: "plate", name: "ignored", weight: 2.5, count: 4, fits: [7, 7] });
    expect(plate.data).toMatchObject({ kind: "plate", name: "", weight: 2.5, count: 4, fits: [7] });
    const dumbbell = await call<Item>("POST", "/equipment", { kind: "dumbbell", weight: 8, count: 2, fits: [7] });
    expect(dumbbell.data).toMatchObject({ kind: "dumbbell", fits: [] });
    await call("DELETE", `/equipment/${plate.data.id}`);
    await call("DELETE", `/equipment/${dumbbell.data.id}`);
  });

  test("rejects bad input and duplicate handle names", async () => {
    for (const bad of [
      { kind: "kettle", weight: 10 },
      { kind: "handle", weight: 10 },
      { kind: "plate", weight: 0 },
      { kind: "plate", weight: 10, count: 0 },
      { kind: "plate", weight: 10, fits: ["x"] },
    ]) {
      expect((await call("POST", "/equipment", bad)).status).toBe(400);
    }
    const dup = await call<Item>("POST", "/equipment", { kind: "handle", name: "Dup", weight: 3 });
    expect((await call("POST", "/equipment", { kind: "handle", name: "dup", weight: 5 })).status).toBe(409);
    await call("DELETE", `/equipment/${dup.data.id}`);
  });
});

describe("workouts, sessions and plans", () => {
  let barId: number;
  let workout: Workout;

  beforeAll(async () => {
    barId = (await call<Item>("POST", "/equipment", { kind: "handle", name: "Plan bar", weight: 28 })).data.id;
    for (const [kind, weight] of [
      ["plate", 25],
      ["plate", 5],
      ["dumbbell", 10],
      ["dumbbell", 12],
      ["dumbbell", 30],
    ] as const) {
      await call("POST", "/equipment", { kind, weight, count: 2 });
    }
  });

  test("creates a workout with its exercises in order, held as they say", async () => {
    const res = await call<Workout>("POST", "/workouts", {
      name: "Plan A",
      position: 1,
      exercises: [
        { name: "Squat", sets: 2, targetReps: "8-12", equipmentId: barId, startWeight: 80 },
        { name: "Curl", sets: 2, targetReps: "10", holding: "pair", garminCount: 2, startWeight: 12 },
        { name: "Plank", sets: 1, targetReps: "60s" },
      ],
    });
    expect(res.status).toBe(201);
    expect(res.data.exercises.map((e) => [e.name, e.holding])).toEqual([
      ["Squat", "balanced"],
      ["Curl", "pair"],
      ["Plank", "stack"],
    ]);
    workout = res.data;
  });

  test("rejects an unknown equipment id, a bad holding and a duplicate name", async () => {
    expect(
      (await call("POST", "/workouts", { name: "Bad", exercises: [{ name: "X", equipmentId: 999999 }] })).status,
    ).toBe(400);
    expect((await call("POST", "/workouts", { name: "Bad", exercises: [{ name: "X", holding: "juggle" }] })).status).toBe(400);
    // A plate or a dumbbell isn't a handle.
    const dumbbell = (await call<Item[]>("GET", "/equipment")).data.find((e) => e.kind === "dumbbell")!;
    const notHandle = await call<{ error: string }>("POST", "/workouts", {
      name: "Bad",
      exercises: [{ name: "X", equipmentId: dumbbell.id }],
    });
    expect(notHandle.status).toBe(400);
    expect(notHandle.data.error).toMatch(/handle/);
    expect((await call("POST", "/workouts", { name: "Plan A", exercises: [] })).status).toBe(409);
    expect((await call("GET", "/workouts/999999")).status).toBe(404);
  });

  test("keeps a link to the workout in any app, and rejects a non-URL", async () => {
    expect(workout.link).toBe("");
    const garmin = "https://connect.garmin.com/modern/workout/123";
    const created = await call<Workout>("POST", "/workouts", { name: "Linked", link: garmin, exercises: [] });
    expect(created.data.link).toBe(garmin);
    const replaced = await call<Workout>("PUT", `/workouts/${created.data.id}`, {
      name: "Linked",
      link: "otherapp://workouts/7",
      exercises: [],
    });
    expect(replaced.data.link).toBe("otherapp://workouts/7");
    // Replacing without a link keeps it; only "" clears it.
    const kept = await call<Workout>("PUT", `/workouts/${created.data.id}`, { name: "Linked", exercises: [] });
    expect(kept.data.link).toBe("otherapp://workouts/7");
    const cleared = await call<Workout>("PUT", `/workouts/${created.data.id}`, { name: "Linked", link: "", exercises: [] });
    expect(cleared.data.link).toBe("");
    for (const link of ["not a url", "javascript:alert(1)", "FILE:///etc/passwd", "data:text/html,x"]) {
      expect((await call("POST", "/workouts", { name: "Bad link", link, exercises: [] })).status).toBe(400);
    }
    await call("DELETE", `/workouts/${created.data.id}`);
  });

  test("the first plan uses start weights, snapped and built", async () => {
    const plan = await call<Plan>("GET", `/workouts/${workout.id}/plan`);
    expect(plan.status).toBe(200);
    const [squat, curl, plank] = plan.data.exercises;
    expect(squat.suggestion).toEqual({ load: 78, garmin: 78, holding: "balanced", handleId: barId, pieces: [25] });
    expect(curl.suggestion).toEqual({ load: 12, garmin: 24, holding: "pair", handleId: null, pieces: [12] });
    expect(plank.suggestion).toMatchObject({ load: 0, pieces: [] });
    expect(squat.last).toBeNull();
    expect(plan.data.equipment.map((e) => e.kind)).toContain("plate");
  });

  test("logging sets with their build drives the next suggestion", async () => {
    const session = await call<{ id: number; workoutName: string }>("POST", "/sessions", { workoutId: workout.id });
    expect(session.status).toBe(201);
    expect(session.data.workoutName).toBe("Plan A");
    const sid = session.data.id;

    for (const setNumber of [1, 2]) {
      const res = await call<LoggedSet>("PUT", `/sessions/${sid}/sets`, {
        exerciseName: "Squat",
        setNumber,
        load: 78,
        status: "up",
        equipmentId: barId,
        holding: "balanced",
        pieces: [25],
      });
      expect(res.status).toBe(200);
      expect(res.data).toEqual({ setNumber, load: 78, status: "up", equipmentId: barId, holding: "balanced", pieces: [25] });
    }
    // A mis-tap fixed by logging the same set again.
    const curl = { exerciseName: "Curl", setNumber: 1, load: 12, holding: "pair", pieces: [12] };
    await call("PUT", `/sessions/${sid}/sets`, { ...curl, status: "down" });
    await call("PUT", `/sessions/${sid}/sets`, { ...curl, status: "keep" });

    // The session in progress is left out of "last time"...
    const during = await call<Plan>("GET", `/workouts/${workout.id}/plan?session=${sid}`);
    expect(during.data.exercises[0].last).toBeNull();

    // ...and counts once it's history.
    const plan = await call<Plan>("GET", `/workouts/${workout.id}/plan`);
    const [squat, curlPlan] = plan.data.exercises;
    expect(squat.last?.sets.map((s) => s.status)).toEqual(["up", "up"]);
    expect(squat.suggestion).toMatchObject({ load: 88, pieces: [25, 5] });
    expect(curlPlan.last?.sets).toEqual([
      { setNumber: 1, load: 12, status: "keep", equipmentId: null, holding: "pair", pieces: [12] },
    ]);
    expect(curlPlan.suggestion).toMatchObject({ load: 12, garmin: 24, pieces: [12] });
  });

  test("rejects a bad set and an unknown session", async () => {
    const set = { exerciseName: "Squat", setNumber: 1, load: 10, status: "up" };
    expect((await call("PUT", "/sessions/999999/sets", set)).status).toBe(404);
    expect((await call("PUT", "/sessions/1/sets", { ...set, status: "maybe" })).status).toBe(400);
    expect((await call("PUT", "/sessions/1/sets", { ...set, pieces: [5] })).status).toBe(400);
    expect((await call("PUT", "/sessions/1/sets", { ...set, holding: "stack", pieces: [-5] })).status).toBe(400);
    expect((await call("POST", "/sessions", { workoutId: 999999 })).status).toBe(404);
  });

  test("opening the same workout again resumes its session with the sets logged so far", async () => {
    const again = await call<{ id: number; sets: (LoggedSet & { exerciseName: string })[] }>("POST", "/sessions", {
      workoutId: workout.id,
    });
    expect(again.status).toBe(200);
    expect(again.data.sets.map((s) => `${s.exerciseName} ${s.setNumber}`)).toEqual(["Curl 1", "Squat 1", "Squat 2"]);
    expect(again.data.sets[1]).toMatchObject({ holding: "balanced", pieces: [25] });
  });

  test("a fresh session never resumes the last one", async () => {
    const fresh = await call<{ id: number; sets: unknown[] }>("POST", "/sessions", {
      workoutId: workout.id,
      fresh: true,
    });
    expect(fresh.status).toBe(201);
    expect(fresh.data.sets).toEqual([]);
  });

  test("deletes a logged set", async () => {
    const sid = (await call<{ id: number }>("POST", "/sessions", { workoutId: workout.id })).data.id;
    await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Plank", setNumber: 1, load: 0, status: "keep" });
    expect((await call("DELETE", `/sessions/${sid}/sets?exercise=Plank&set=1`)).status).toBe(204);
    expect((await call("DELETE", `/sessions/${sid}/sets?exercise=Plank&set=1`)).status).toBe(404);
  });

  test("the next plan follows the rotation after the last logged workout", async () => {
    const b = await call<Workout>("POST", "/workouts", { name: "Plan B", position: 2, exercises: [] });
    const next = await call<Plan>("GET", "/plan/next");
    expect(next.status).toBe(200);
    // Plan A (position 1) has logged sets, so Plan B comes next.
    expect(next.data.workout.id).toBe(b.data.id);
  });

  test("replacing a workout keeps history (keyed by exercise name)", async () => {
    const res = await call<Workout>("PUT", `/workouts/${workout.id}`, {
      name: "Plan A",
      position: 1,
      exercises: [{ name: "Squat", sets: 2, equipmentId: barId }],
    });
    expect(res.status).toBe(200);
    expect(res.data.exercises).toHaveLength(1);
    const plan = await call<Plan>("GET", `/workouts/${workout.id}/plan`);
    expect(plan.data.exercises[0].suggestion.load).toBe(88);
  });

  test("history lists sessions per exercise, newest first, with their builds", async () => {
    const names = await call<{ name: string; sessions: number }[]>("GET", "/history/exercises");
    expect(names.data.find((n) => n.name === "Squat")?.sessions).toBe(1);
    const history = await call<{ workoutName: string; sets: LoggedSet[] }[]>("GET", "/history?exercise=squat");
    expect(history.data).toHaveLength(1);
    expect(history.data[0]).toMatchObject({ workoutName: "Plan A" });
    expect(history.data[0].sets.map((s) => s.pieces)).toEqual([[25], [25]]);
    expect((await call("GET", "/history")).status).toBe(400);
  });

  test("a handle in use stays a handle", async () => {
    const res = await call("PUT", `/equipment/${barId}`, { kind: "plate", weight: 28, count: 2 });
    expect(res.status).toBe(409);
    expect((await call<Item[]>("GET", "/equipment")).data.find((e) => e.id === barId)?.kind).toBe("handle");
  });

  test("deleting a handle keeps its sets, without the handle", async () => {
    const handle = await call<Item>("POST", "/equipment", { kind: "handle", name: "Short-lived", weight: 3 });
    const w = await call<Workout>("POST", "/workouts", {
      name: "Short",
      position: 50,
      exercises: [{ name: "Press", sets: 1, equipmentId: handle.data.id }],
    });
    const sid = (await call<{ id: number }>("POST", "/sessions", { workoutId: w.data.id })).data.id;
    await call("PUT", `/sessions/${sid}/sets`, {
      exerciseName: "Press",
      setNumber: 1,
      load: 13,
      status: "keep",
      equipmentId: handle.data.id,
      holding: "balanced",
      pieces: [5],
    });
    expect((await call("DELETE", `/equipment/${handle.data.id}`)).status).toBe(204);
    const history = await call<{ sets: LoggedSet[] }[]>("GET", "/history?exercise=Press");
    expect(history.data[0].sets[0]).toMatchObject({ load: 13, equipmentId: null, pieces: [5] });
    // Balanced with no handle left: a stack.
    const plan = await call<Plan>("GET", `/workouts/${w.data.id}/plan`);
    expect(plan.data.exercises[0].suggestion).toMatchObject({ holding: "stack", handleId: null, load: 13 });
    await call("DELETE", `/workouts/${w.data.id}`);
  });

  test("deleting a workout keeps its sessions' history", async () => {
    expect((await call("DELETE", `/workouts/${workout.id}`)).status).toBe(204);
    const history = await call<unknown[]>("GET", "/history?exercise=Squat");
    expect(history.data).toHaveLength(1);
  });
});

describe("sets held another way, or typed by hand", () => {
  test("the next plan starts held like the last set, and keeps a typed weight", async () => {
    const w = await call<Workout>("POST", "/workouts", {
      name: "Switch",
      position: 99,
      exercises: [
        { name: "Goblet", sets: 1, holding: "pair" },
        { name: "Fly", sets: 1, holding: "pair" },
      ],
    });
    const sid = (await call<{ id: number }>("POST", "/sessions", { workoutId: w.data.id })).data.id;

    // 10 + 12 held as one (both hands on them).
    await call("PUT", `/sessions/${sid}/sets`, {
      exerciseName: "Goblet",
      setNumber: 1,
      load: 22,
      status: "keep",
      holding: "stack",
      pieces: [10, 12],
    });
    // A weight typed by hand.
    await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Fly", setNumber: 1, load: 18, status: "keep", holding: "pair" });
    expect(
      (await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Fly", setNumber: 1, load: 18, status: "keep", equipmentId: 999999 }))
        .status,
    ).toBe(404);
    const plate = (await call<Item[]>("GET", "/equipment")).data.find((e) => e.kind === "plate")!;
    expect(
      (await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Fly", setNumber: 1, load: 18, status: "keep", equipmentId: plate.id }))
        .status,
    ).toBe(400);
    expect(
      (await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Fly", setNumber: 1, load: 18, status: "keep", equipmentId: "x" }))
        .status,
    ).toBe(400);

    const plan = await call<Plan>("GET", `/workouts/${w.data.id}/plan`);
    const [goblet, fly] = plan.data.exercises;
    expect(goblet.suggestion).toEqual({ load: 22, garmin: 22, holding: "stack", handleId: null, pieces: [12, 10] });
    expect(fly.suggestion).toMatchObject({ load: 18, holding: "pair", pieces: null });
  });
});

describe("rotations", () => {
  const ids: Record<string, number> = {};
  const next = async (rotation: string) =>
    call<Plan>("GET", `/plan/next?rotation=${encodeURIComponent(rotation)}`);
  const logOne = async (name: string) => {
    const sid = (await call<{ id: number }>("POST", "/sessions", { workoutId: ids[name] })).data.id;
    await call("PUT", `/sessions/${sid}/sets`, { exerciseName: `${name} lift`, setNumber: 1, load: 0, status: "keep" });
  };

  beforeAll(async () => {
    for (const [name, rotation, position] of [
      ["Rot Lower A", "Rot Lower", 10],
      ["Rot Lower B", "Rot Lower", 11],
      ["Rot Upper A", "Rot Upper", 20],
      ["Rot Upper B", "Rot Upper", 21],
      ["Rot Upper C", "Rot Upper", 22],
    ] as const) {
      ids[name] = (await call<Workout>("POST", "/workouts", { name, rotation, position, exercises: [] })).data.id;
    }
  });

  test("keeps a workout's rotation, trimmed; an update without one keeps it", async () => {
    const created = await call<Workout>("POST", "/workouts", { name: "Rot label", rotation: "  Legs ", exercises: [] });
    expect(created.data.rotation).toBe("Legs");
    const kept = await call<Workout>("PUT", `/workouts/${created.data.id}`, { name: "Rot label", exercises: [] });
    expect(kept.data.rotation).toBe("Legs");
    const cleared = await call<Workout>("PUT", `/workouts/${created.data.id}`, { name: "Rot label", rotation: "", exercises: [] });
    expect(cleared.data.rotation).toBe("");
    expect((await call<Workout>("POST", "/workouts", { name: "Rot none", exercises: [] })).data.rotation).toBe("");
    for (const rotation of [7, "x".repeat(101)]) {
      expect((await call("POST", "/workouts", { name: "Rot bad", rotation, exercises: [] })).status).toBe(400);
    }
    await call("DELETE", `/workouts/${created.data.id}`);
  });

  test("each rotation advances on its own: lower, upper, upper", async () => {
    expect((await next("Rot Lower")).data.workout.id).toBe(ids["Rot Lower A"]);
    expect((await next("Rot Upper")).data.workout.id).toBe(ids["Rot Upper A"]);

    await logOne("Rot Lower A");
    expect((await next("Rot Lower")).data.workout.id).toBe(ids["Rot Lower B"]);
    expect((await next("Rot Upper")).data.workout.id).toBe(ids["Rot Upper A"]);

    await logOne("Rot Upper A");
    await logOne("Rot Upper B");
    expect((await next("Rot Upper")).data.workout.id).toBe(ids["Rot Upper C"]);
    expect((await next("Rot Lower")).data.workout.id).toBe(ids["Rot Lower B"]);

    await logOne("Rot Lower B");
    expect((await next("Rot Lower")).data.workout.id).toBe(ids["Rot Lower A"]);
    expect((await next("Rot Upper")).data.workout.id).toBe(ids["Rot Upper C"]);
  });

  test("a rotation goes on from its last logged workout that still exists", async () => {
    // Upper A, B, C: B is logged last, then deleted. Its session can't be
    // told apart from any other rotation's, so Upper goes on after Upper A.
    await logOne("Rot Upper A");
    await logOne("Rot Upper B");
    await call("DELETE", `/workouts/${ids["Rot Upper B"]}`);
    expect((await next("Rot Upper")).data.workout.id).toBe(ids["Rot Upper C"]);
  });

  test("a rotation with no workouts has no next one", async () => {
    const res = await call<{ error: string }>("GET", "/plan/next?rotation=Nope");
    expect(res.status).toBe(404);
    expect(res.data.error).toMatch(/rotation/);
  });
});
