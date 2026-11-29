import type { Equipment, SetStatus } from "./loads";

export type { Equipment, EquipmentKind, PlatePair, SetStatus } from "./loads";

export interface WorkoutExercise {
  id: number;
  position: number;
  name: string;
  sets: number;
  targetReps: string;
  notes: string;
  rest: string;
  equipmentId: number | null;
  /** How many implements count on the Garmin (dumbbells: 1 or 2). */
  garminCount: number;
  startWeight: number | null;
}

export interface Workout {
  id: number;
  name: string;
  position: number;
  notes: string;
  exercises: WorkoutExercise[];
}

export interface LoggedSet {
  setNumber: number;
  load: number;
  status: SetStatus;
}

export interface PastSession {
  sessionId: number;
  workoutName: string;
  date: string;
  sets: LoggedSet[];
}

export interface Suggestion {
  load: number;
  /** The number to type on the Garmin. */
  garmin: number;
  /** Barbell only: how to load it. */
  build: { bar: number; perSide: number[] } | null;
}

export interface PlannedExercise extends WorkoutExercise {
  equipment: Equipment | null;
  /** Every load the equipment can be set to, ascending. */
  loads: number[];
  /** What to lift this time; null when there's nothing to go on yet. */
  suggestion: Suggestion | null;
  /** The last time this exercise was logged, if ever. */
  last: PastSession | null;
}

export interface WorkoutPlan {
  workout: Omit<Workout, "exercises">;
  exercises: PlannedExercise[];
}

export interface Bindings {
  DB: D1Database;
  // Shared secret checked on every request - see src/auth.ts. This app has
  // no multi-user auth, just a single owner keeping strangers out (see
  // CLAUDE.md's "Auth model").
  API_PASSPHRASE: string;
}
