import { describe, expect, test } from "vitest";

import type { Equipment } from "../src/loads";
import { nextWorkoutId, planExercise, startEquipment } from "../src/plan";
import type { PastSession, WorkoutExercise } from "../src/types";

const bar: Equipment = {
  id: 1,
  name: "Bar",
  kind: "barbell",
  barWeight: 28,
  plates: [
    { weight: 25, pairs: 1 },
    { weight: 10, pairs: 2 },
    { weight: 5, pairs: 1 },
  ],
  weights: [],
};

const dumbbells: Equipment = {
  id: 2,
  name: "Dumbbells",
  kind: "weights",
  barWeight: null,
  plates: [],
  weights: [10, 12, 30],
};

const exercise: WorkoutExercise = {
  id: 1,
  position: 0,
  name: "Squat",
  sets: 3,
  targetReps: "8-12",
  notes: "",
  rest: "",
  equipmentId: 1,
  garminCount: 1,
  startWeight: null,
};

function session(...sets: Array<[number, number, "up" | "keep" | "down"]>): PastSession {
  return {
    sessionId: 1,
    workoutName: "Lower D",
    date: "2026-11-28 12:00:00",
    sets: sets.map(([setNumber, load, status]) => ({ setNumber, load, status, equipmentId: null })),
  };
}

describe("planExercise", () => {
  test("no history and no start weight: no suggestion", () => {
    const planned = planExercise(exercise, bar, null);
    expect(planned.suggestion).toBeNull();
    expect(planned.loads[0]).toBe(28);
  });

  test("start weight is snapped to a buildable load", () => {
    const planned = planExercise({ ...exercise, startWeight: 80 }, bar, null);
    expect(planned.suggestion).toEqual({ load: 78, garmin: 78, build: { bar: 28, perSide: [25] } });
  });

  test("all sets 'up' moves to the next buildable load", () => {
    const planned = planExercise(exercise, bar, session([1, 78, "up"], [2, 78, "up"], [3, 78, "up"]));
    // 78 = 25/side; next per-side step is 30 (25 + 5) -> 88.
    expect(planned.suggestion?.load).toBe(88);
    expect(planned.suggestion?.build).toEqual({ bar: 28, perSide: [25, 5] });
  });

  test("a session cut short doesn't count as ready to go up", () => {
    const planned = planExercise(exercise, bar, session([1, 78, "up"]));
    expect(planned.suggestion?.load).toBe(78);
  });

  test("any 'down' moves one step lower; the last set's load is the base", () => {
    const planned = planExercise(exercise, bar, session([1, 78, "keep"], [2, 88, "down"]));
    expect(planned.suggestion?.load).toBe(78);
  });

  test("dumbbells: Garmin number counts both when garminCount is 2", () => {
    const planned = planExercise(
      { ...exercise, sets: 2, equipmentId: 2, garminCount: 2 },
      dumbbells,
      session([1, 12, "up"], [2, 12, "up"]),
    );
    // One dumbbell up at a time: 12 + 12 -> 12 + 30, i.e. 21 per dumbbell.
    expect(planned.suggestion).toEqual({ load: 21, garmin: 42, build: null });
    expect(planned.loads).toEqual([10, 11, 12, 21, 30]);
  });

  test("dumbbells: one counting on the Garmin never pairs", () => {
    const planned = planExercise(
      { ...exercise, sets: 2, equipmentId: 2, garminCount: 1 },
      dumbbells,
      session([1, 12, "up"], [2, 12, "up"]),
    );
    expect(planned.suggestion).toEqual({ load: 30, garmin: 30, build: null });
  });

  test("bodyweight never gets a suggestion", () => {
    const planned = planExercise(
      { ...exercise, startWeight: 10 },
      { ...bar, kind: "bodyweight" },
      session([1, 0, "up"]),
    );
    expect(planned.suggestion).toBeNull();
  });

  test("no equipment: keeps the logged load as-is", () => {
    const planned = planExercise({ ...exercise, equipmentId: null }, null, session([1, 50, "up"]));
    expect(planned.suggestion).toEqual({ load: 50, garmin: 50, build: null });
  });
});

describe("startEquipment", () => {
  const byId = (id: number | null) => [bar, dumbbells].find((q) => q.id === id) ?? null;

  test("the exercise's own equipment without history", () => {
    expect(startEquipment(exercise, null, byId)).toBe(bar);
  });

  test("what the last session's last set was lifted with", () => {
    const last = session([1, 78, "keep"], [2, 12, "keep"]);
    last.sets[1].equipmentId = 2;
    expect(startEquipment(exercise, last, byId)).toBe(dumbbells);
  });

  test("the exercise's own when the last set was entered by hand or its equipment is gone", () => {
    expect(startEquipment(exercise, session([1, 18, "keep"]), byId)).toBe(bar);
    const gone = session([1, 18, "keep"]);
    gone.sets[0].equipmentId = 99;
    expect(startEquipment(exercise, gone, byId)).toBe(bar);
  });
});

describe("planExercise with a weight entered by hand", () => {
  test("keep suggests the exact weight; up steps to the next buildable one", () => {
    const own = { ...exercise, equipmentId: 2, sets: 1 };
    expect(planExercise(own, dumbbells, session([1, 18, "keep"])).suggestion?.load).toBe(18);
    expect(planExercise(own, dumbbells, session([1, 18, "up"])).suggestion?.load).toBe(30);
  });
});

describe("nextWorkoutId", () => {
  test("follows the rotation and wraps around", () => {
    expect(nextWorkoutId([3, 1, 2], 3)).toBe(1);
    expect(nextWorkoutId([3, 1, 2], 2)).toBe(3);
  });

  test("starts at the first workout without usable history", () => {
    expect(nextWorkoutId([3, 1, 2], null)).toBe(3);
    expect(nextWorkoutId([3, 1, 2], 99)).toBe(3);
    expect(nextWorkoutId([], null)).toBeNull();
  });
});
