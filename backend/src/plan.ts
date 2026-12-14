// Turns stored rows into what the workout screen shows: the load to lift
// this time, the number to type on the Garmin, and how to build it.
// Pure (no I/O) so it's unit-tested directly (test/plan.test.ts).
import {
  buildFor,
  buildOptions,
  canBuild,
  garminWeight,
  kindsNear,
  kindsOf,
  nextLoad,
  normalize,
  sessionStatus,
  snap,
  type Holding,
  type Item,
} from "./loads";
import type { LoggedSet, PastSession, PlannedExercise, WorkoutExercise } from "./types";

const lastSetOf = (last: PastSession | null): LoggedSet | null =>
  last && last.sets.length > 0 ? last.sets.reduce((a, b) => (b.setNumber > a.setNumber ? b : a)) : null;

/**
 * How an exercise starts: held like the last session's last set (if that
 * set recorded it), else like the exercise itself.
 */
export function startBuild(
  exercise: WorkoutExercise,
  last: PastSession | null,
  items: Item[],
): { holding: Holding; handleId: number | null } {
  const lastSet = lastSetOf(last);
  return lastSet?.holding
    ? normalize(items, lastSet.holding, lastSet.equipmentId)
    : normalize(items, exercise.holding, exercise.equipmentId);
}

export function planExercise(
  exercise: WorkoutExercise,
  items: Item[],
  last: PastSession | null,
): PlannedExercise {
  const { holding, handleId } = startBuild(exercise, last, items);
  const lastSet = lastSetOf(last);
  // Step with the kind of piece used last time (dumbbells stay dumbbells);
  // with no recorded build, the kind that comes closest to the weight.
  const target = lastSet ? lastSet.load : exercise.startWeight;
  const kinds = lastSet?.pieces?.length
    ? kindsOf(items, holding, handleId, lastSet.pieces)
    : target != null && target > 0
      ? kindsNear(items, holding, handleId, target)
      : undefined;
  const options = buildOptions(items, holding, handleId, kinds);
  const loads = options.map((o) => o.load);

  let load: number;
  if (lastSet && last) {
    const status = sessionStatus(
      last.sets.map((s) => s.status),
      exercise.sets,
    );
    load = nextLoad(loads, lastSet.load, status);
  } else if (exercise.startWeight != null) {
    load = snap(loads, exercise.startWeight);
  } else {
    load = loads[0] ?? 0;
  }
  // Fewest pieces, but the very build of last time when it's the same
  // load and can still be built from what's owned.
  const sameAsLast =
    lastSet?.pieces != null &&
    lastSet.load === load &&
    lastSet.holding === holding &&
    lastSet.equipmentId === handleId &&
    canBuild(items, holding, handleId, lastSet.pieces);
  const pieces = sameAsLast ? lastSet!.pieces : buildFor(options, load);
  return {
    ...exercise,
    suggestion: { load, garmin: garminWeight(load, exercise.garminCount), holding, handleId, pieces },
    last,
  };
}

/**
 * The workout after the most recent session's, in rotation order
 * (`ids` sorted by position); the first one when there's no history or
 * the last workout no longer exists.
 */
export function nextWorkoutId(ids: number[], lastWorkoutId: number | null): number | null {
  if (ids.length === 0) return null;
  const i = lastWorkoutId == null ? -1 : ids.indexOf(lastWorkoutId);
  return i === -1 ? ids[0] : ids[(i + 1) % ids.length];
}
