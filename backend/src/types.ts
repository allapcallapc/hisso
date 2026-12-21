import type { Holding, Item, SetStatus } from "./loads";

export type { Build, Holding, Item, ItemKind, SetStatus } from "./loads";

export interface WorkoutExercise {
  id: number;
  position: number;
  name: string;
  sets: number;
  targetReps: string;
  notes: string;
  rest: string;
  /** How the weight is held, unless a set says otherwise. */
  holding: Holding;
  /** The handle it's lifted on (an equipment item of kind "handle"); null = none. */
  equipmentId: number | null;
  /** The Garmin number is the load (one hand for a pair) times this. */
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
  /** The rotation it belongs to (e.g. "Upper"); '' = none. Each rotation has its own next workout. */
  rotation: string;
  exercises: WorkoutExercise[];
}

export interface LoggedSet {
  setNumber: number;
  load: number;
  status: SetStatus;
  /** The handle it was lifted on; null = none. */
  equipmentId: number | null;
  /** Null = logged before builds were recorded. */
  holding: Holding | null;
  /** The build's pieces (see Build); null = typed by hand, or logged before builds. */
  pieces: number[] | null;
}

export interface PastSession {
  sessionId: number;
  workoutName: string;
  date: string;
  sets: LoggedSet[];
}

/** What to lift this time, and how to build it. */
export interface Suggestion {
  load: number;
  /** The number to type on the Garmin. */
  garmin: number;
  holding: Holding;
  /** The handle to use; null = none. */
  handleId: number | null;
  /** The fewest pieces that build `load` (see Build); null = it can't be built exactly. */
  pieces: number[] | null;
}

export interface PlannedExercise extends WorkoutExercise {
  suggestion: Suggestion;
  /** The last time this exercise was logged, if ever. */
  last: PastSession | null;
}

export interface WorkoutPlan {
  workout: Omit<Workout, "exercises">;
  exercises: PlannedExercise[];
  /** Everything the user owns, to build any set from. */
  equipment: Item[];
}
