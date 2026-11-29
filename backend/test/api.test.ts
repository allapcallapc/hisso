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

interface ExerciseJson {
  id: number;
  name: string;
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
    expect(await res.json()).toEqual({ ok: true });
  });
});

describe("exercises", () => {
  test("adds and lists exercises, sorted by name", async () => {
    for (const name of ["Squat", "bench press"]) {
      const res = await fetch(`${BASE_URL}/exercises`, {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ name: `  ${name}  ` }),
      });
      expect(res.status).toBe(201);
      const created = await json<ExerciseJson>(res);
      expect(created.name).toBe(name);
      expect(typeof created.id).toBe("number");
    }

    const res = await fetch(`${BASE_URL}/exercises`, { headers: authHeaders() });
    expect(res.status).toBe(200);
    const names = (await json<ExerciseJson[]>(res)).map((e) => e.name);
    expect(names).toEqual(["bench press", "Squat"]);
  });

  test("rejects an empty name", async () => {
    const res = await fetch(`${BASE_URL}/exercises`, {
      method: "POST",
      headers: authHeaders(),
      body: JSON.stringify({ name: "   " }),
    });
    expect(res.status).toBe(400);
  });

  test("rejects a name that is too long", async () => {
    const res = await fetch(`${BASE_URL}/exercises`, {
      method: "POST",
      headers: authHeaders(),
      body: JSON.stringify({ name: "x".repeat(101) }),
    });
    expect(res.status).toBe(400);
  });

  test("rejects a body that isn't JSON", async () => {
    const res = await fetch(`${BASE_URL}/exercises`, {
      method: "POST",
      headers: authHeaders(),
      body: "not json",
    });
    expect(res.status).toBe(400);
  });
});
