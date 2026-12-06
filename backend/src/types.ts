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
  /** A URL that opens this workout elsewhere (e.g. Garmin Connect); '' = none. */
  link: string;
  exercises: WorkoutExercise[];
}

export interface LoggedSet {
  setNumber: number;
  load: number;
  status: SetStatus;
  /** The equipment it was lifted with; null = the exercise's own (or entered by hand). */
  equipmentId: number | null;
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
  /**
   * The equipment to start on: what the last session's last set was lifted
   * with, else the exercise's own (`equipmentId`).
   */
  equipment: Equipment | null;
  /** Every load the equipment can be set to, ascending. */
  loads: number[];
  /** What to lift this time; null when there's nothing to go on yet. */
  suggestion: Suggestion | null;
  /** The last time this exercise was logged, if ever. */
  last: PastSession | null;
}

export interface EquipmentWithLoads extends Equipment {
  /** Every load it can be set to, ascending. */
  loads: number[];
}

export interface WorkoutPlan {
  workout: Omit<Workout, "exercises">;
  exercises: PlannedExercise[];
  /** All the user's equipment, to switch to mid-set. */
  equipment: EquipmentWithLoads[];
}
