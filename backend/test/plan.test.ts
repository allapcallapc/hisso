import { describe, expect, test } from "vitest";

import { nextWorkoutId, planExercise, startBuild } from "../src/plan";
import type { Holding, LoggedSet, PastSession, WorkoutExercise } from "../src/types";
import { BAR, DB_HANDLE, items } from "./fixtures";

const squat: WorkoutExercise = {
  id: 1,
  position: 0,
  name: "Squat",
  sets: 3,
  targetReps: "5-7",
  notes: "",
  rest: "",
  holding: "balanced",
  equipmentId: BAR,
  garminCount: 1,
  startWeight: null,
};

const goblet: WorkoutExercise = { ...squat, name: "Goblet Squat", holding: "stack", equipmentId: null };

type SetSpec = [number, number, LoggedSet["status"], Partial<LoggedSet>?];

function session(...sets: SetSpec[]): PastSession {
  return {
    sessionId: 1,
    workoutId: 1,
    workoutName: "Lower D",
    date: "2026-11-28 12:00:00",
    sets: sets.map(([setNumber, load, status, extra]) => ({
      setNumber,
      load,
      status,
      equipmentId: null,
      holding: null,
      pieces: null,
      ...extra,
    })),
  };
}

const built = (holding: Holding, equipmentId: number | null, pieces: number[]) => ({ holding, equipmentId, pieces });

describe("planExercise", () => {
  test("no history and no start weight: the lightest build", () => {
    expect(planExercise(squat, items, null).suggestion).toEqual({
      load: 17,
      garmin: 17,
      holding: "balanced",
      handleId: BAR,
      pieces: [],
    });
  });

  test("start weight is snapped to a buildable load", () => {
    expect(planExercise({ ...squat, startWeight: 70 }, items, null).suggestion).toMatchObject({
      load: 72,
      pieces: [22, 5.5],
    });
  });

  test("all sets 'up' moves to the next buildable load, with its plates", () => {
    const b = built("balanced", BAR, [22, 2.75]);
    const planned = planExercise(squat, items, session([1, 66.5, "up", b], [2, 66.5, "up", b], [3, 66.5, "up", b]));
    expect(planned.suggestion).toMatchObject({ load: 72, garmin: 72, pieces: [22, 5.5] });
  });

  test("a session cut short doesn't go up; keeping keeps last time's very build", () => {
    // 22.5 per end could also be 11 + 11 + ... but last time's pieces stay.
    const planned = planExercise(squat, items, session([1, 66.5, "up", built("balanced", BAR, [22, 2.75])]));
    expect(planned.suggestion).toMatchObject({ load: 66.5, pieces: [22, 2.75] });
  });

  test("any 'down' moves one step lower from the last set", () => {
    const b = built("balanced", BAR, [22, 5.5]);
    expect(planExercise(squat, items, session([1, 66.5, "keep"], [2, 72, "down", b])).suggestion.load).toBe(66.5);
  });

  test("10 + 8 steps with dumbbells, not plates", () => {
    const b = built("stack", null, [12, 5]);
    const planned = planExercise(goblet, items, session([1, 17, "up", b], [2, 17, "up", b], [3, 17, "up", b]));
    expect(planned.suggestion).toMatchObject({ load: 18, holding: "stack", handleId: null, pieces: [10, 8] });
  });

  test("starts held like the last set, even if the exercise says otherwise", () => {
    const b = built("stack", DB_HANDLE, [44, 11]);
    expect(startBuild(goblet, session([1, 58, "keep", b]), items)).toEqual({ holding: "stack", handleId: DB_HANDLE });
    expect(planExercise(goblet, items, session([1, 58, "keep", b])).suggestion).toMatchObject({
      load: 58,
      pieces: [44, 11],
    });
  });

  test("old logs (no build) start held like the exercise, and step from their number", () => {
    expect(startBuild(squat, session([1, 70, "keep"]), items)).toEqual({ holding: "balanced", handleId: BAR });
    const planned = planExercise({ ...squat, sets: 1 }, items, session([1, 70, "up"]));
    expect(planned.suggestion).toMatchObject({ load: 72, pieces: [22, 5.5] });
  });

  test("a weight typed by hand: keep suggests it exactly, unbuilt", () => {
    const typed = { holding: "stack" as const, pieces: null };
    expect(planExercise({ ...goblet, sets: 1 }, items, session([1, 19.5, "keep", typed])).suggestion).toMatchObject({
      load: 19.5,
      pieces: null,
    });
  });

  test("a pair: the number is one hand, times garminCount on the Garmin", () => {
    const curl = { ...squat, holding: "pair" as const, equipmentId: DB_HANDLE, sets: 1, garminCount: 2 };
    const planned = planExercise(curl, items, session([1, 19, "up", built("pair", DB_HANDLE, [5.5, 2.5])]));
    expect(planned.suggestion).toMatchObject({ load: 24, garmin: 48, pieces: [5.5, 5] });
  });

  test("old logs (no build) of dumbbells step with dumbbells, not plates", () => {
    const row = { ...goblet, holding: "pair" as const, sets: 1 };
    // 30 per hand: plates could make 30.25 (22 + 5.5 + 2.75), dumbbells 32.
    expect(planExercise(row, items, session([1, 30, "up"])).suggestion).toMatchObject({ load: 32, pieces: [30, 2] });
  });

  test("last time's build that can't be made any more is rebuilt", () => {
    const b = built("balanced", BAR, [44]);
    const noBigPlates = items.filter((i) => i.weight !== 44);
    expect(planExercise(squat, noBigPlates, session([1, 105, "keep", b])).suggestion).toMatchObject({
      load: 105,
      pieces: [22, 11, 5.5, 5.5],
    });
  });

  test("a handle that's gone means none", () => {
    const gone = session([1, 18, "keep", built("stack", 99, [10, 8])]);
    expect(startBuild(goblet, gone, items)).toEqual({ holding: "stack", handleId: null });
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
