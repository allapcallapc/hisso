// Turns stored rows into what the workout screen shows: the load to lift
// this time, the number to type on the Garmin, and how to build it.
// Pure (no I/O) so it's unit-tested directly (test/plan.test.ts).
import {
  buildBarbell,
  garminWeight,
  loadsFor,
  nextLoad,
  sessionStatus,
  snap,
  type Equipment,
} from "./loads";
import type { PastSession, PlannedExercise, Suggestion, WorkoutExercise } from "./types";

function suggestLoad(
  exercise: WorkoutExercise,
  loads: number[],
  last: PastSession | null,
): number | null {
  if (last && last.sets.length > 0) {
    const lastSet = last.sets.reduce((a, b) => (b.setNumber > a.setNumber ? b : a));
    const status = sessionStatus(
      last.sets.map((s) => s.status),
      exercise.sets,
    );
    return nextLoad(loads, lastSet.load, status);
  }
  if (exercise.startWeight != null) {
    return loads.length > 0 ? snap(loads, exercise.startWeight) : exercise.startWeight;
  }
  return null;
}

/**
 * The equipment an exercise starts on: what the last session's last set
 * was lifted with, if it still exists; else the exercise's own.
 */
export function startEquipment(
  exercise: WorkoutExercise,
  last: PastSession | null,
  byId: (id: number | null) => Equipment | null,
): Equipment | null {
  const lastSet = last?.sets.reduce((a, b) => (b.setNumber > a.setNumber ? b : a));
  return byId(lastSet?.equipmentId ?? null) ?? byId(exercise.equipmentId);
}

export function planExercise(
  exercise: WorkoutExercise,
  equipment: Equipment | null,
  last: PastSession | null,
): PlannedExercise {
  const loads = loadsFor(equipment, exercise.garminCount);
  let suggestion: Suggestion | null = null;
  if (equipment?.kind !== "bodyweight") {
    const load = suggestLoad(exercise, loads, last);
    if (load != null) {
      suggestion = {
        load,
        garmin: garminWeight(equipment, load, exercise.garminCount),
        build:
          equipment?.kind === "barbell"
            ? buildBarbell(load, equipment.barWeight ?? 0, equipment.plates)
            : null,
      };
    }
  }
  return { ...exercise, equipment, loads, suggestion, last };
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
