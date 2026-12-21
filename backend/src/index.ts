import { Hono } from "hono";
import { cors } from "hono/cors";
import { requirePassphrase } from "./auth";
import {
  EQUIPMENT_COLUMNS,
  exerciseHistory,
  lastSession,
  listEquipment,
  listWorkouts,
  toEquipment,
  type EquipmentRow,
} from "./db";
import { nextWorkoutId, planExercise } from "./plan";
import type { Bindings } from "./bindings";
import type { LoggedSet, WorkoutPlan } from "./types";
import {
  parseEquipment,
  parseId,
  parseName,
  parseSet,
  parseWorkout,
  type ExerciseInput,
} from "./validation";

const app = new Hono<{ Bindings: Bindings }>();

// The Flutter web app is served from a different origin (GitHub Pages)
// than this Worker, so every request is cross-origin. `origin: "*"` is
// safe since auth is a passphrase in an Authorization header, not a
// cookie - there's no session for a wildcard origin to leak.
app.use(
  "*",
  cors({
    origin: "*",
    allowHeaders: ["Content-Type", "Authorization"],
    allowMethods: ["GET", "POST", "PUT", "DELETE", "OPTIONS"],
  }),
);
app.use("*", requirePassphrase);

const body = (c: { req: { json: () => Promise<unknown> } }) => c.req.json().catch(() => null);

/** D1 surfaces constraint failures as plain Errors - map the ones users can cause. */
function constraintError(error: unknown): { status: 400 | 409; message: string } | null {
  const message = error instanceof Error ? error.message : String(error);
  if (message.includes("UNIQUE")) return { status: 409, message: "That name is already used." };
  if (message.includes("NOT_A_HANDLE")) {
    return { status: 400, message: "An equipmentId must be a handle's id (not a plate or a dumbbell)." };
  }
  if (message.includes("HANDLE_IN_USE")) {
    return { status: 409, message: "This handle is used by exercises or logged sets: it has to stay a handle." };
  }
  if (message.includes("FOREIGN KEY")) {
    return { status: 400, message: "An equipmentId doesn't match any equipment (use a handle's id)." };
  }
  return null;
}

app.get("/health", (c) => c.json({ ok: true }));

// ---------------------------------------------------------------- equipment

app.get("/equipment", async (c) => c.json(await listEquipment(c.env.DB)));

app.post("/equipment", async (c) => {
  const parsed = parseEquipment(await body(c));
  if (!parsed.ok) return c.json({ error: parsed.error }, 400);
  const e = parsed.value;
  try {
    const row = await c.env.DB.prepare(
      `insert into equipment (kind, name, weight, count, fits) values (?, ?, ?, ?, ?)
       returning ${EQUIPMENT_COLUMNS}`,
    )
      .bind(e.kind, e.name, e.weight, e.count, JSON.stringify(e.fits))
      .first<EquipmentRow>();
    return c.json(toEquipment(row!), 201);
  } catch (error) {
    const known = constraintError(error);
    if (known) return c.json({ error: known.message }, known.status);
    throw error;
  }
});

app.put("/equipment/:id", async (c) => {
  const id = parseId(c.req.param("id"));
  if (id === null) return c.json({ error: "Not found." }, 404);
  const parsed = parseEquipment(await body(c));
  if (!parsed.ok) return c.json({ error: parsed.error }, 400);
  const e = parsed.value;
  try {
    const row = await c.env.DB.prepare(
      `update equipment set kind = ?, name = ?, weight = ?, count = ?, fits = ?
       where id = ? returning ${EQUIPMENT_COLUMNS}`,
    )
      .bind(e.kind, e.name, e.weight, e.count, JSON.stringify(e.fits), id)
      .first<EquipmentRow>();
    if (!row) return c.json({ error: "Not found." }, 404);
    return c.json(toEquipment(row));
  } catch (error) {
    const known = constraintError(error);
    if (known) return c.json({ error: known.message }, known.status);
    throw error;
  }
});

app.delete("/equipment/:id", async (c) => {
  const id = parseId(c.req.param("id"));
  if (id === null) return c.json({ error: "Not found." }, 404);
  const { meta } = await c.env.DB.prepare("delete from equipment where id = ?").bind(id).run();
  if (meta.changes === 0) return c.json({ error: "Not found." }, 404);
  return c.body(null, 204);
});

// ----------------------------------------------------------------- workouts

const INSERT_EXERCISE = `insert into workout_exercises
  (workout_id, position, name, sets, target_reps, notes, rest, holding, equipment_id, garmin_count, start_weight)
  values ((select id from workouts where name = ?), ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`;

function exerciseInserts(db: D1Database, workoutName: string, exercises: ExerciseInput[]) {
  return exercises.map((e, position) =>
    db
      .prepare(INSERT_EXERCISE)
      .bind(
        workoutName,
        position,
        e.name,
        e.sets,
        e.targetReps,
        e.notes,
        e.rest,
        e.holding,
        e.equipmentId,
        e.garminCount,
        e.startWeight,
      ),
  );
}

app.get("/workouts", async (c) => c.json(await listWorkouts(c.env.DB)));

app.get("/workouts/:id", async (c) => {
  const id = parseId(c.req.param("id"));
  const [workout] = id === null ? [] : await listWorkouts(c.env.DB, id);
  return workout ? c.json(workout) : c.json({ error: "Not found." }, 404);
});

// Creating a workout writes the workout row and every exercise row, which
// must succeed or fail together - one of the few places .batch() is the
// right tool (see CLAUDE.md).
app.post("/workouts", async (c) => {
  const parsed = parseWorkout(await body(c));
  if (!parsed.ok) return c.json({ error: parsed.error }, 400);
  const w = parsed.value;
  const db = c.env.DB;
  try {
    await db.batch([
      db
        .prepare("insert into workouts (name, position, notes, link, rotation) values (?, ?, ?, ?, ?)")
        .bind(w.name, w.position, w.notes, w.link ?? "", w.rotation ?? ""),
      ...exerciseInserts(db, w.name, w.exercises),
    ]);
  } catch (error) {
    const known = constraintError(error);
    if (known) return c.json({ error: known.message }, known.status);
    throw error;
  }
  const row = await db.prepare("select id from workouts where name = ?").bind(w.name).first<{ id: number }>();
  const [workout] = await listWorkouts(db, row!.id);
  return c.json(workout, 201);
});

// Replaces the workout and all its exercises. History survives: it's keyed
// by exercise name, not by exercise row.
app.put("/workouts/:id", async (c) => {
  const id = parseId(c.req.param("id"));
  if (id === null) return c.json({ error: "Not found." }, 404);
  const parsed = parseWorkout(await body(c));
  if (!parsed.ok) return c.json({ error: parsed.error }, 400);
  const w = parsed.value;
  const db = c.env.DB;
  const exists = await db.prepare("select 1 as found from workouts where id = ?").bind(id).first();
  if (!exists) return c.json({ error: "Not found." }, 404);
  try {
    await db.batch([
      db
        .prepare(
          `update workouts set name = ?, position = ?, notes = ?, link = coalesce(?, link),
           rotation = coalesce(?, rotation) where id = ?`,
        )
        .bind(w.name, w.position, w.notes, w.link, w.rotation, id),
      db.prepare("delete from workout_exercises where workout_id = ?").bind(id),
      ...exerciseInserts(db, w.name, w.exercises),
    ]);
  } catch (error) {
    const known = constraintError(error);
    if (known) return c.json({ error: known.message }, known.status);
    throw error;
  }
  const [workout] = await listWorkouts(db, id);
  return c.json(workout);
});

app.delete("/workouts/:id", async (c) => {
  const id = parseId(c.req.param("id"));
  if (id === null) return c.json({ error: "Not found." }, 404);
  const { meta } = await c.env.DB.prepare("delete from workouts where id = ?").bind(id).run();
  if (meta.changes === 0) return c.json({ error: "Not found." }, 404);
  return c.body(null, 204);
});

// --------------------------------------------------------------------- plan

async function buildPlan(
  db: D1Database,
  workoutId: number,
  excludeSessionId: number | null,
): Promise<WorkoutPlan | null> {
  const [[workout], equipment] = await Promise.all([listWorkouts(db, workoutId), listEquipment(db)]);
  if (!workout) return null;
  const lasts = await Promise.all(
    workout.exercises.map((e) => lastSession(db, e.name, workout.id, excludeSessionId)),
  );
  const { exercises, ...rest } = workout;
  return {
    workout: rest,
    exercises: exercises.map((e, i) => planExercise(e, equipment, lasts[i])),
    equipment,
  };
}

/** `?session=<id>`: the session in progress, left out of "last time". */
const sessionParam = (raw: string | undefined) => parseId(raw);

app.get("/workouts/:id/plan", async (c) => {
  const id = parseId(c.req.param("id"));
  const plan = id === null ? null : await buildPlan(c.env.DB, id, sessionParam(c.req.query("session")));
  return plan ? c.json(plan) : c.json({ error: "Not found." }, 404);
});

// The next workout in the rotation: the one after the last workout that
// actually got sets logged (opening a workout and backing out doesn't count).
// `?rotation=Upper` keeps to the workouts of that rotation ('' = the
// unlabelled ones), so each rotation advances on its own however they're
// interleaved; without it, every workout is one rotation.
app.get("/plan/next", async (c) => {
  const db = c.env.DB;
  const raw = c.req.query("rotation");
  const rotation = raw === undefined ? null : raw.trim();
  const logged = "exists (select 1 from set_logs l where l.session_id = s.id)";
  const order = "order by s.started_at desc, s.id desc limit 1";
  const idsQuery = db.prepare(
    `select id from workouts ${rotation === null ? "" : "where rotation = ?"}
     order by position, name collate nocase, id`,
  );
  // A rotation's last session must be of one of its workouts (still
  // existing); without one, a deleted workout's session restarts the list.
  const lastQuery =
    rotation === null
      ? db.prepare(`select s.workout_id from sessions s where ${logged} ${order}`)
      : db
          .prepare(
            `select s.workout_id from sessions s join workouts w on w.id = s.workout_id
             where w.rotation = ? and ${logged} ${order}`,
          )
          .bind(rotation);
  const [{ results: ids }, last] = await Promise.all([
    (rotation === null ? idsQuery : idsQuery.bind(rotation)).all<{ id: number }>(),
    lastQuery.first<{ workout_id: number | null }>(),
  ]);
  const nextId = nextWorkoutId(
    ids.map((r: { id: number }) => r.id),
    last?.workout_id ?? null,
  );
  const plan = nextId === null ? null : await buildPlan(db, nextId, null);
  if (plan) return c.json(plan);
  return c.json({ error: rotation === null ? "No workouts yet." : "No workouts in this rotation." }, 404);
});

// ----------------------------------------------------------------- sessions

/**
 * Opening the same workout again within this many hours resumes its
 * session instead of starting a new one - so leaving the app mid-workout
 * neither loses the sets already logged nor turns the half-done session
 * into "last time".
 */
const RESUME_HOURS = 4;

const SESSION_COLUMNS =
  "id, workout_id as workoutId, workout_name as workoutName, started_at as startedAt" as const;

/** A set row with its pieces parsed back from JSON. */
const withPieces = <T extends { pieces: string | null }>(row: T) => ({
  ...row,
  pieces: row.pieces == null ? null : (JSON.parse(row.pieces) as number[]),
});

// Starts a session, or resumes a recent one of the same workout (200
// instead of 201) unless `fresh` is true (the last one was ended). Either
// way the answer carries the sets logged so far.
app.post("/sessions", async (c) => {
  const b = (await body(c)) as { workoutId?: unknown; fresh?: unknown } | null;
  const workoutId = typeof b?.workoutId === "number" ? b.workoutId : null;
  if (workoutId === null) return c.json({ error: "workoutId is required." }, 400);
  const db = c.env.DB;
  let status: 200 | 201 = 200;
  let session = b?.fresh === true ? null : await db
    .prepare(
      `select ${SESSION_COLUMNS} from sessions
       where workout_id = ? and started_at > datetime('now', ?)
       order by started_at desc, id desc limit 1`,
    )
    .bind(workoutId, `-${RESUME_HOURS} hours`)
    .first<{ id: number }>();
  if (!session) {
    status = 201;
    session = await db
      .prepare(
        `insert into sessions (workout_id, workout_name)
         select id, name from workouts where id = ?
         returning ${SESSION_COLUMNS}`,
      )
      .bind(workoutId)
      .first<{ id: number }>();
  }
  if (!session) return c.json({ error: "Workout not found." }, 404);
  const { results: sets } = await db
    .prepare(
      `select exercise_name as exerciseName, set_number as setNumber, load, status,
              equipment_id as equipmentId, holding, pieces
       from set_logs where session_id = ? order by exercise_name, set_number`,
    )
    .bind(session.id)
    .all<{ pieces: string | null }>();
  return c.json({ ...session, sets: sets.map(withPieces) }, status);
});

// Logging the same set again overwrites it (fix a mis-tap).
app.put("/sessions/:id/sets", async (c) => {
  const sessionId = parseId(c.req.param("id"));
  if (sessionId === null) return c.json({ error: "Not found." }, 404);
  const parsed = parseSet(await body(c));
  if (!parsed.ok) return c.json({ error: parsed.error }, 400);
  const s = parsed.value;
  try {
    const row = await c.env.DB.prepare(
      `insert into set_logs (session_id, exercise_name, set_number, load, status, equipment_id, holding, pieces)
       values (?, ?, ?, ?, ?, ?, ?, ?)
       on conflict (session_id, exercise_name, set_number)
       do update set load = excluded.load, status = excluded.status,
                     equipment_id = excluded.equipment_id, holding = excluded.holding,
                     pieces = excluded.pieces, logged_at = datetime('now')
       returning set_number as setNumber, load, status, equipment_id as equipmentId, holding, pieces`,
    )
      .bind(
        sessionId,
        s.exerciseName,
        s.setNumber,
        s.load,
        s.status,
        s.equipmentId,
        s.holding,
        s.pieces === null ? null : JSON.stringify(s.pieces),
      )
      .first<Omit<LoggedSet, "pieces"> & { pieces: string | null }>();
    return c.json(withPieces(row!));
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    if (message.includes("NOT_A_HANDLE")) return c.json({ error: constraintError(error)!.message }, 400);
    if (message.includes("FOREIGN KEY")) {
      return c.json({ error: "Session or equipment not found." }, 404);
    }
    throw error;
  }
});

app.delete("/sessions/:id/sets", async (c) => {
  const sessionId = parseId(c.req.param("id"));
  const setNumber = parseId(c.req.query("set"));
  const name = parseName(c.req.query("exercise"), "exercise");
  if (sessionId === null || setNumber === null || !name.ok) {
    return c.json({ error: "Not found." }, 404);
  }
  const { meta } = await c.env.DB.prepare(
    "delete from set_logs where session_id = ? and exercise_name = ? collate nocase and set_number = ?",
  )
    .bind(sessionId, name.value, setNumber)
    .run();
  if (meta.changes === 0) return c.json({ error: "Not found." }, 404);
  return c.body(null, 204);
});

// ------------------------------------------------------------------ history

app.get("/history/exercises", async (c) => {
  const { results } = await c.env.DB.prepare(
    `select l.exercise_name as name, max(s.started_at) as lastDate,
            count(distinct l.session_id) as sessions
     from set_logs l join sessions s on s.id = l.session_id
     group by lower(l.exercise_name)
     order by l.exercise_name collate nocase`,
  ).all();
  return c.json(results);
});

app.get("/history", async (c) => {
  const name = parseName(c.req.query("exercise"), "exercise");
  if (!name.ok) return c.json({ error: name.error }, 400);
  const rawLimit = Number(c.req.query("limit") ?? 50);
  const limit = Number.isInteger(rawLimit) && rawLimit > 0 ? Math.min(rawLimit, 500) : 50;
  return c.json(await exerciseHistory(c.env.DB, name.value, limit));
});

export default app;
