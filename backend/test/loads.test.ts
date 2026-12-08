import { describe, expect, test } from "vitest";

import {
  barbellLoads,
  buildBarbell,
  garminWeight,
  loadsFor,
  pairLoads,
  nextLoad,
  sessionStatus,
  snap,
  type Equipment,
} from "../src/loads";

const plates = [
  { weight: 25, pairs: 1 },
  { weight: 10, pairs: 2 },
  { weight: 5, pairs: 1 },
  { weight: 2.5, pairs: 1 },
];

const barbell: Equipment = {
  id: 1,
  name: "Bar",
  kind: "barbell",
  barWeight: 28,
  plates,
  weights: [],
};

const dumbbells: Equipment = {
  id: 2,
  name: "Dumbbells",
  kind: "weights",
  barWeight: null,
  plates: [],
  weights: [12, 2, 30, 5, 3, 8, 10, 5],
};

describe("barbell", () => {
  test("lists every total from the plate pairs, bar included", () => {
    const loads = barbellLoads(28, plates);
    expect(loads[0]).toBe(28);
    expect(loads).toContain(33); // 2.5 per side
    expect(loads.at(-1)).toBe(28 + 2 * 52.5);
    expect(new Set(loads).size).toBe(loads.length);
  });

  test("builds a total with the fewest plates, heaviest first", () => {
    expect(buildBarbell(78, 28, plates)).toEqual({ bar: 28, perSide: [25] });
    expect(buildBarbell(83, 28, plates)).toEqual({ bar: 28, perSide: [25, 2.5] });
    expect(buildBarbell(28, 28, plates)).toEqual({ bar: 28, perSide: [] });
  });

  test("returns null for a total it can't build", () => {
    expect(buildBarbell(29, 28, plates)).toBeNull();
    expect(buildBarbell(20, 28, plates)).toBeNull();
    expect(buildBarbell(500, 28, plates)).toBeNull();
  });
});

describe("kilogram plates in pounds", () => {
  const kgPlates = [
    { weight: 44, pairs: 1 },
    { weight: 22, pairs: 1 },
    { weight: 11, pairs: 1 },
    { weight: 5.5, pairs: 1 },
    { weight: 2.75, pairs: 1 },
  ];

  test("2.75 lb plates add up exactly", () => {
    const loads = barbellLoads(17, kgPlates);
    expect(loads.slice(0, 4)).toEqual([17, 22.5, 28, 33.5]);
    expect(loads.at(-1)).toBe(17 + 2 * 85.25);
  });

  test("builds 22.5 with one 2.75 per side", () => {
    expect(buildBarbell(22.5, 17, kgPlates)).toEqual({ bar: 17, perSide: [2.75] });
  });
});

describe("loadsFor", () => {
  test("weights are deduplicated and sorted", () => {
    expect(loadsFor(dumbbells)).toEqual([2, 3, 5, 8, 10, 12, 30]);
  });

  test("both dumbbells counting adds uneven pairs, one step apart", () => {
    // 2+3, 3+5, ... averaged per dumbbell: the Garmin still gets load x 2.
    expect(loadsFor(dumbbells, 2)).toEqual([2, 2.5, 3, 4, 5, 6.5, 8, 9, 10, 11, 12, 21, 30]);
    expect(loadsFor(barbell, 2)).toEqual(loadsFor(barbell));
  });

  test("an uneven pair is one step: one dumbbell up at a time", () => {
    const loads = pairLoads([25, 27.5, 30]);
    expect(loads).toEqual([25, 26.25, 27.5, 28.75, 30]);
    expect(nextLoad(loads, 25, "up")).toBe(26.25);
    expect(nextLoad(loads, 26.25, "up")).toBe(27.5);
    expect(nextLoad(loads, 26.25, "down")).toBe(25);
    expect(garminWeight(dumbbells, 26.25, 2)).toBe(52.5);
  });

  test("a three-decimal pair load still gives the exact Garmin number", () => {
    // 22 + 24.75 (2.75 lb steps) = 23.375 per dumbbell.
    expect(pairLoads([22, 24.75])).toEqual([22, 23.375, 24.75]);
    expect(garminWeight(dumbbells, 23.375, 2)).toBe(46.75);
  });

  test("bodyweight and missing equipment have no loads", () => {
    expect(loadsFor(null)).toEqual([]);
    expect(loadsFor({ ...barbell, kind: "bodyweight" })).toEqual([]);
  });
});

describe("progression", () => {
  const loads = [2, 3, 5, 8, 10, 12, 30];

  test("session status: all up -> up, any down -> down, else keep", () => {
    expect(sessionStatus(["up", "up", "up"])).toBe("up");
    expect(sessionStatus(["up", "keep", "up"])).toBe("keep");
    expect(sessionStatus(["up", "down"])).toBe("down");
    expect(sessionStatus([])).toBe("keep");
  });

  test("going up needs every planned set logged up", () => {
    expect(sessionStatus(["up"], 3)).toBe("keep");
    expect(sessionStatus(["up", "up"], 3)).toBe("keep");
    expect(sessionStatus(["up", "up", "up"], 3)).toBe("up");
    // An extra set beyond the plan still counts.
    expect(sessionStatus(["up", "up", "up", "up"], 3)).toBe("up");
    // A partial session can still go down.
    expect(sessionStatus(["down"], 3)).toBe("down");
  });

  test("next load moves one available step", () => {
    expect(nextLoad(loads, 10, "up")).toBe(12);
    expect(nextLoad(loads, 12, "up")).toBe(30);
    expect(nextLoad(loads, 10, "down")).toBe(8);
    expect(nextLoad(loads, 10, "keep")).toBe(10);
  });

  test("stays put at either end of the range", () => {
    expect(nextLoad(loads, 30, "up")).toBe(30);
    expect(nextLoad(loads, 2, "down")).toBe(2);
  });

  test("steps from a load the equipment can't build (entered by hand)", () => {
    expect(snap(loads, 9)).toBe(8);
    expect(nextLoad(loads, 18, "keep")).toBe(18);
    expect(nextLoad(loads, 18, "up")).toBe(30);
    expect(nextLoad(loads, 18, "down")).toBe(12);
    expect(nextLoad(loads, 9, "up")).toBe(10);
  });

  test("no equipment keeps the last load as-is", () => {
    expect(nextLoad([], 42, "up")).toBe(42);
  });
});

describe("garminWeight", () => {
  test("dumbbells multiply by how many count on the Garmin", () => {
    expect(garminWeight(dumbbells, 30, 2)).toBe(60);
    expect(garminWeight(dumbbells, 30, 1)).toBe(30);
  });

  test("a barbell load is already the total", () => {
    expect(garminWeight(barbell, 116, 2)).toBe(116);
  });
});
