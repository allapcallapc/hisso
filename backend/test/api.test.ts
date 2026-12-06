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

interface Equipment {
  id: number;
  name: string;
  kind: string;
  barWeight: number | null;
  plates: { weight: number; pairs: number }[];
  weights: number[];
}

interface Workout {
  id: number;
  name: string;
  position: number;
  link: string;
  exercises: { id: number; name: string; equipmentId: number | null; garminCount: number }[];
}

interface Plan {
  workout: { id: number; name: string };
  exercises: {
    name: string;
    loads: number[];
    suggestion: { load: number; garmin: number; build: { bar: number; perSide: number[] } | null } | null;
    equipment: { id: number } | null;
    last: { sets: { setNumber: number; load: number; status: string; equipmentId: number | null }[] } | null;
  }[];
  equipment: { id: number; loads: number[] }[];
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
    const created = await call<Equipment>("POST", "/equipment", {
      name: "Test bar",
      kind: "barbell",
      barWeight: 28,
      plates: [{ weight: 25, pairs: 1 }],
    });
    expect(created.status).toBe(201);
    expect(created.data).toMatchObject({ name: "Test bar", kind: "barbell", barWeight: 28, weights: [] });

    const list = await call<Equipment[]>("GET", "/equipment");
    expect(list.data.map((e) => e.name)).toContain("Test bar");

    const updated = await call<Equipment>("PUT", `/equipment/${created.data.id}`, {
      name: "Test bar",
      kind: "barbell",
      barWeight: 45,
      plates: [{ weight: 10, pairs: 2 }],
    });
    expect(updated.status).toBe(200);
    expect(updated.data.barWeight).toBe(45);

    expect((await call("DELETE", `/equipment/${created.data.id}`)).status).toBe(204);
    expect((await call("DELETE", `/equipment/${created.data.id}`)).status).toBe(404);
  });

  test("weights are deduplicated and sorted", async () => {
    const created = await call<Equipment>("POST", "/equipment", {
      name: "Test dumbbells",
      kind: "weights",
      weights: [30, 5, 5, 12],
    });
    expect(created.data.weights).toEqual([5, 12, 30]);
  });

  test("rejects bad input and duplicate names", async () => {
    expect((await call("POST", "/equipment", { name: "X", kind: "kettle" })).status).toBe(400);
    expect((await call("POST", "/equipment", { name: "X", kind: "weights", weights: [] })).status).toBe(400);
    expect(
      (await call("POST", "/equipment", { name: "X", kind: "barbell", barWeight: 20, plates: [{ weight: 10, pairs: 0 }] }))
        .status,
    ).toBe(400);
    await call("POST", "/equipment", { name: "Dup", kind: "bodyweight" });
    expect((await call("POST", "/equipment", { name: "Dup", kind: "bodyweight" })).status).toBe(409);
  });
});

describe("workouts, sessions and plans", () => {
  let barId: number;
  let dumbbellsId: number;
  let workout: Workout;

  beforeAll(async () => {
    barId = (
      await call<Equipment>("POST", "/equipment", {
        name: "Plan bar",
        kind: "barbell",
        barWeight: 28,
        plates: [
          { weight: 25, pairs: 1 },
          { weight: 5, pairs: 1 },
        ],
      })
    ).data.id;
    dumbbellsId = (
      await call<Equipment>("POST", "/equipment", { name: "Plan dumbbells", kind: "weights", weights: [10, 12, 30] })
    ).data.id;
  });

  test("creates a workout with its exercises in order", async () => {
    const res = await call<Workout>("POST", "/workouts", {
      name: "Plan A",
      position: 1,
      exercises: [
        { name: "Squat", sets: 2, targetReps: "8-12", equipmentId: barId, startWeight: 80 },
        { name: "Curl", sets: 2, targetReps: "10", equipmentId: dumbbellsId, garminCount: 2, startWeight: 12 },
        { name: "Plank", sets: 1, targetReps: "60s" },
      ],
    });
    expect(res.status).toBe(201);
    expect(res.data.exercises.map((e) => e.name)).toEqual(["Squat", "Curl", "Plank"]);
    workout = res.data;
  });

  test("rejects an unknown equipment id and a duplicate name", async () => {
    expect(
      (await call("POST", "/workouts", { name: "Bad", exercises: [{ name: "X", equipmentId: 999999 }] })).status,
    ).toBe(400);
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
    expect(squat.suggestion).toEqual({ load: 78, garmin: 78, build: { bar: 28, perSide: [25] } });
    expect(curl.suggestion).toEqual({ load: 12, garmin: 24, build: null });
    expect(plank.suggestion).toBeNull();
    expect(squat.last).toBeNull();
  });

  test("logging sets drives the next suggestion", async () => {
    const session = await call<{ id: number; workoutName: string }>("POST", "/sessions", { workoutId: workout.id });
    expect(session.status).toBe(201);
    expect(session.data.workoutName).toBe("Plan A");
    const sid = session.data.id;

    for (const setNumber of [1, 2]) {
      const res = await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Squat", setNumber, load: 78, status: "up" });
      expect(res.status).toBe(200);
    }
    // A mis-tap fixed by logging the same set again.
    await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Curl", setNumber: 1, load: 12, status: "down" });
    await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Curl", setNumber: 1, load: 12, status: "keep" });

    // The session in progress is left out of "last time"...
    const during = await call<Plan>("GET", `/workouts/${workout.id}/plan?session=${sid}`);
    expect(during.data.exercises[0].last).toBeNull();

    // ...and counts once it's history.
    const plan = await call<Plan>("GET", `/workouts/${workout.id}/plan`);
    const [squat, curl] = plan.data.exercises;
    expect(squat.last?.sets.map((s) => s.status)).toEqual(["up", "up"]);
    expect(squat.suggestion?.load).toBe(88); // 25 + 5 per side
    expect(curl.last?.sets).toEqual([{ setNumber: 1, load: 12, status: "keep", equipmentId: null }]);
    expect(curl.suggestion).toMatchObject({ load: 12, garmin: 24 });
  });

  test("rejects a bad set and an unknown session", async () => {
    expect((await call("PUT", "/sessions/999999/sets", { exerciseName: "Squat", setNumber: 1, load: 10, status: "up" })).status).toBe(404);
    expect((await call("PUT", "/sessions/1/sets", { exerciseName: "Squat", setNumber: 1, load: 10, status: "maybe" })).status).toBe(400);
    expect((await call("POST", "/sessions", { workoutId: 999999 })).status).toBe(404);
  });

  test("opening the same workout again resumes its session with the sets logged so far", async () => {
    const again = await call<{ id: number; sets: { exerciseName: string; setNumber: number }[] }>(
      "POST",
      "/sessions",
      { workoutId: workout.id },
    );
    expect(again.status).toBe(200);
    expect(again.data.sets.map((s) => `${s.exerciseName} ${s.setNumber}`)).toEqual([
      "Curl 1",
      "Squat 1",
      "Squat 2",
    ]);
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
    expect(plan.data.exercises[0].suggestion?.load).toBe(88);
  });

  test("history lists sessions per exercise, newest first", async () => {
    const names = await call<{ name: string; sessions: number }[]>("GET", "/history/exercises");
    expect(names.data.find((n) => n.name === "Squat")?.sessions).toBe(1);
    const history = await call<{ workoutName: string; sets: unknown[] }[]>("GET", "/history?exercise=squat");
    expect(history.data).toHaveLength(1);
    expect(history.data[0]).toMatchObject({ workoutName: "Plan A" });
    expect(history.data[0].sets).toHaveLength(2);
    expect((await call("GET", "/history")).status).toBe(400);
  });

  test("deleting a workout keeps its sessions' history", async () => {
    expect((await call("DELETE", `/workouts/${workout.id}`)).status).toBe(204);
    const history = await call<unknown[]>("GET", "/history?exercise=Squat");
    expect(history.data).toHaveLength(1);
  });
});

describe("sets lifted with other equipment, or entered by hand", () => {
  test("the next plan starts on the equipment last used, and keeps a hand-entered weight", async () => {
    const dumbbellsId = (
      await call<Equipment>("POST", "/equipment", { name: "Switch dumbbells", kind: "weights", weights: [10, 12, 30] })
    ).data.id;
    const barId = (
      await call<Equipment>("POST", "/equipment", {
        name: "Switch bar",
        kind: "barbell",
        barWeight: 3,
        plates: [{ weight: 5, pairs: 2 }],
      })
    ).data.id;
    const w = await call<Workout>("POST", "/workouts", {
      name: "Switch",
      position: 99,
      exercises: [
        { name: "Raise", sets: 1, equipmentId: dumbbellsId },
        { name: "Fly", sets: 1, equipmentId: dumbbellsId },
      ],
    });
    const sid = (await call<{ id: number }>("POST", "/sessions", { workoutId: w.data.id })).data.id;

    const switched = await call<{ equipmentId: number | null }>("PUT", `/sessions/${sid}/sets`, {
      exerciseName: "Raise",
      setNumber: 1,
      load: 13,
      status: "keep",
      equipmentId: barId,
    });
    expect(switched.status).toBe(200);
    expect(switched.data.equipmentId).toBe(barId);
    // 10 + 8 held in each hand: not a weight the dumbbells come in.
    await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Fly", setNumber: 1, load: 18, status: "keep" });
    expect(
      (
        await call("PUT", `/sessions/${sid}/sets`, {
          exerciseName: "Fly",
          setNumber: 1,
          load: 18,
          status: "keep",
          equipmentId: 999999,
        })
      ).status,
    ).toBe(404);
    expect(
      (await call("PUT", `/sessions/${sid}/sets`, { exerciseName: "Fly", setNumber: 1, load: 18, status: "keep", equipmentId: "x" }))
        .status,
    ).toBe(400);

    const plan = await call<Plan>("GET", `/workouts/${w.data.id}/plan`);
    const [raise, fly] = plan.data.exercises;
    expect(raise.equipment?.id).toBe(barId);
    expect(raise.loads).toEqual([3, 13, 23]);
    expect(raise.suggestion).toEqual({ load: 13, garmin: 13, build: { bar: 3, perSide: [5] } });
    expect(fly.equipment?.id).toBe(dumbbellsId);
    expect(fly.suggestion?.load).toBe(18);
    expect(plan.data.equipment.find((q) => q.id === dumbbellsId)?.loads).toEqual([10, 12, 30]);
  });
});
