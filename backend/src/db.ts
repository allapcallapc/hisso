// Row <-> API shape conversion, and the multi-row reads the routes share.
import type { Holding, Item, ItemKind } from "./loads";
import type { PastSession, SetStatus, Workout, WorkoutExercise } from "./types";

export interface EquipmentRow {
  id: number;
  kind: string;
  name: string;
  weight: number;
  count: number;
  fits: string;
}

export function toEquipment(row: EquipmentRow): Item {
  return {
    id: row.id,
    kind: row.kind as ItemKind,
    name: row.name,
    weight: row.weight,
    count: row.count,
    fits: JSON.parse(row.fits),
  };
}

interface WorkoutRow {
  id: number;
  name: string;
  position: number;
  notes: string;
  link: string;
}

interface ExerciseRow {
  id: number;
  workout_id: number;
  position: number;
  name: string;
  sets: number;
  target_reps: string;
  notes: string;
  rest: string;
  holding: string;
  equipment_id: number | null;
  garmin_count: number;
  start_weight: number | null;
}

function toExercise(row: ExerciseRow): WorkoutExercise {
  return {
    id: row.id,
    position: row.position,
    name: row.name,
    sets: row.sets,
    targetReps: row.target_reps,
    notes: row.notes,
    rest: row.rest,
    holding: row.holding as Holding,
    equipmentId: row.equipment_id,
    garminCount: row.garmin_count,
    startWeight: row.start_weight,
  };
}

export const EQUIPMENT_COLUMNS = "id, kind, name, weight, count, fits" as const;

/** Handles by name, then plates and dumbbells heaviest first. */
export async function listEquipment(db: D1Database): Promise<Item[]> {
  const { results } = await db
    .prepare(
      `select ${EQUIPMENT_COLUMNS} from equipment
       order by case kind when 'handle' then 0 when 'plate' then 1 else 2 end,
                case kind when 'handle' then name end collate nocase, weight desc, id`,
    )
    .all<EquipmentRow>();
  return results.map(toEquipment);
}

/** Every workout with its exercises, in rotation order (or just `id`). */
export async function listWorkouts(db: D1Database, id?: number): Promise<Workout[]> {
  const where = id === undefined ? "" : "where id = ?";
  const workoutsQuery = db.prepare(
    `select id, name, position, notes, link from workouts ${where} order by position, name collate nocase, id`,
  );
  const exercisesQuery = db.prepare(
    `select id, workout_id, position, name, sets, target_reps, notes, rest, holding, equipment_id, garmin_count, start_weight
     from workout_exercises ${id === undefined ? "" : "where workout_id = ?"} order by workout_id, position, id`,
  );
  const [workouts, exercises] = await Promise.all([
    (id === undefined ? workoutsQuery : workoutsQuery.bind(id)).all<WorkoutRow>(),
    (id === undefined ? exercisesQuery : exercisesQuery.bind(id)).all<ExerciseRow>(),
  ]);
  return workouts.results.map((w) => ({
    ...w,
    exercises: exercises.results.filter((e) => e.workout_id === w.id).map(toExercise),
  }));
}

interface LogRow {
  session_id: number;
  workout_id: number | null;
  workout_name: string;
  started_at: string;
  set_number: number;
  load: number;
  status: string;
  equipment_id: number | null;
  holding: string | null;
  pieces: string | null;
}

function groupSessions(rows: LogRow[]): PastSession[] {
  const sessions: PastSession[] = [];
  for (const row of rows) {
    let session = sessions.find((s) => s.sessionId === row.session_id);
    if (!session) {
      session = {
        sessionId: row.session_id,
        workoutId: row.workout_id,
        workoutName: row.workout_name,
        date: row.started_at,
        sets: [],
      };
      sessions.push(session);
    }
    session.sets.push({
      setNumber: row.set_number,
      load: row.load,
      status: row.status as SetStatus,
      equipmentId: row.equipment_id,
      holding: row.holding as Holding | null,
      pieces: row.pieces == null ? null : JSON.parse(row.pieces),
    });
  }
  return sessions;
}

/**
 * The most recent session that logged `exerciseName` - preferring one of
 * the same workout (the same lift can have different rep targets in
 * different workouts), else from any workout. Sessions in
 * `excludeSessionId` (the one in progress) are skipped.
 */
export async function lastSession(
  db: D1Database,
  exerciseName: string,
  workoutId: number,
  excludeSessionId: number | null,
): Promise<PastSession | null> {
  const { results } = await db
    .prepare(
      `select l.session_id, s.workout_id, coalesce(w.name, s.workout_name) as workout_name, s.started_at, l.set_number, l.load, l.status, l.equipment_id, l.holding, l.pieces
       from set_logs l join sessions s on s.id = l.session_id left join workouts w on w.id = s.workout_id
       where l.session_id = (
         select l2.session_id from set_logs l2 join sessions s2 on s2.id = l2.session_id
         where l2.exercise_name = ?1 collate nocase and l2.session_id != ?3
         order by (s2.workout_id = ?2) desc, s2.started_at desc, s2.id desc
         limit 1)
       and l.exercise_name = ?1 collate nocase
       order by l.set_number`,
    )
    .bind(exerciseName, workoutId, excludeSessionId ?? 0)
    .all<LogRow>();
  return groupSessions(results)[0] ?? null;
}

/** Every session that logged `exerciseName`, newest first. */
export async function exerciseHistory(
  db: D1Database,
  exerciseName: string,
  limit: number,
): Promise<PastSession[]> {
  const { results } = await db
    .prepare(
      `select l.session_id, s.workout_id, coalesce(w.name, s.workout_name) as workout_name, s.started_at, l.set_number, l.load, l.status, l.equipment_id, l.holding, l.pieces
       from set_logs l join sessions s on s.id = l.session_id left join workouts w on w.id = s.workout_id
       where l.exercise_name = ?1 collate nocase
         and l.session_id in (
           select l2.session_id from set_logs l2 join sessions s2 on s2.id = l2.session_id
           where l2.exercise_name = ?1 collate nocase
           group by l2.session_id
           order by max(s2.started_at) desc, l2.session_id desc
           limit ?2)
       order by s.started_at desc, s.id desc, l.set_number`,
    )
    .bind(exerciseName, limit)
    .all<LogRow>();
  return groupSessions(results);
}
