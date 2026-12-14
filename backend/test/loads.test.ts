import { describe, expect, test } from "vitest";

import {
  buildFor,
  buildOptions,
  canBuild,
  garminWeight,
  kindsNear,
  kindsOf,
  loadOf,
  nextLoad,
  normalize,
  pool,
  sessionStatus,
  snap,
} from "../src/loads";
import { BAR, DB_HANDLE, items } from "./fixtures";

const loads = (...args: Parameters<typeof buildOptions>) => buildOptions(...args).map((o) => o.load);

describe("balanced (a barbell)", () => {
  const options = buildOptions(items, "balanced", BAR);

  test("starts at the empty bar and steps by the smallest plate pair", () => {
    expect(options[0]).toEqual({ load: 17, pieces: [] });
    expect(loads(items, "balanced", BAR).slice(0, 4)).toEqual([17, 22.5, 28, 33.5]);
  });

  test("builds a load with the fewest plates, heaviest first", () => {
    expect(buildFor(options, 72)).toEqual([22, 5.5]);
    expect(buildFor(options, 66.5)).toEqual([22, 2.75]);
    expect(buildFor(options, 73)).toBeNull();
  });

  test("only takes plates that fit the handle, two of each per use", () => {
    expect(pool(items, "balanced", BAR).map((p) => [p.weight, p.uses])).toEqual([
      [44, 1],
      [22, 1],
      [11, 1],
      [5.5, 2],
      [2.75, 1],
    ]);
    // Every plate on: 17 + 2 * (44 + 22 + 11 + 5.5 + 5.5 + 2.75).
    expect(options.at(-1)?.load).toBe(198.5);
  });

  test("without a handle it's a stack", () => {
    expect(normalize(items, "balanced", null)).toEqual({ holding: "stack", handleId: null });
    expect(normalize(items, "balanced", 99)).toEqual({ holding: "stack", handleId: null });
  });
});

describe("stack", () => {
  test("10 + 8 in one hand (or both hands on them) is 18", () => {
    expect(loadOf(items, { holding: "stack", handleId: null, pieces: [10, 8] })).toBe(18);
    // 18 isn't a dumbbell, but two of them build it.
    expect(buildFor(buildOptions(items, "stack", null, ["dumbbell"]), 18)).toEqual([10, 8]);
  });

  test("with no handle: dumbbells and plates that fit anything, one of each per use", () => {
    const p = pool(items, "stack", null);
    expect(p.find((x) => x.weight === 30)).toEqual({ weight: 30, kind: "dumbbell", uses: 2 });
    expect(p.find((x) => x.weight === 44)).toEqual({ weight: 44, kind: "plate", uses: 2 });
    // The dumbbells' own plates stay on their handle; a 5 is still a dumbbell.
    expect(p.find((x) => x.weight === 5)).toEqual({ weight: 5, kind: "dumbbell", uses: 2 });
    expect(p.find((x) => x.weight === 2.5)).toBeUndefined();
  });

  test("a suggested stack never mixes dumbbells and plates", () => {
    const options = buildOptions(items, "stack", null);
    expect(buildFor(options, 18)).toEqual([10, 8]);
    expect(buildFor(options, 55)).toEqual([44, 11]);
    // 11 + 5.5 + 3 would make it, but mixed.
    expect(buildFor(options, 19.5)).toBeNull();
  });

  test("empty is bodyweight only", () => {
    expect(buildOptions(items, "stack", null)[0]).toEqual({ load: 0, pieces: [] });
  });

  test("steps stay with the kind of piece in use", () => {
    expect(kindsOf(items, "stack", null, [10, 8])).toEqual(["dumbbell"]);
    expect(kindsOf(items, "stack", null, [11])).toEqual(["plate"]);
    expect(nextLoad(loads(items, "stack", null, ["dumbbell"]), 17, "up")).toBe(18);
    expect(nextLoad(loads(items, "stack", null, ["plate"]), 11, "up")).toBe(13.75);
  });

  test("on a handle: everything on one end, the handle's own plates included", () => {
    expect(loadOf(items, { holding: "stack", handleId: DB_HANDLE, pieces: [44, 11] })).toBe(58);
    const p = pool(items, "stack", DB_HANDLE);
    expect(p.find((x) => x.weight === 5)?.uses).toBe(4);
    expect(p.find((x) => x.weight === 44)?.uses).toBe(2);
  });
});

describe("pair", () => {
  test("two loaded handles: one hand's load, each plate counted 4 times", () => {
    expect(loadOf(items, { holding: "pair", handleId: DB_HANDLE, pieces: [5.5, 5] })).toBe(24);
    const p = pool(items, "pair", DB_HANDLE);
    expect(p.map((x) => [x.weight, x.uses])).toEqual([
      [5.5, 1],
      [5, 1],
      [2.5, 1],
    ]);
    expect(loads(items, "pair", DB_HANDLE)).toEqual([3, 8, 13, 14, 18, 19, 24, 29]);
  });

  test("two dumbbells: one per hand, never empty", () => {
    const options = buildOptions(items, "pair", null, ["dumbbell"]);
    expect(options[0]).toEqual({ load: 2, pieces: [2] });
    expect(buildFor(options, 30)).toEqual([30]);
    // Only one pair of each: no 30 + 30 per hand.
    expect(options.at(-1)?.load).toBe(70);
  });
});

describe("progression", () => {
  const dumbbells = [2, 3, 5, 8, 10, 12, 30];

  test("session status: all up -> up, any down -> down, else keep", () => {
    expect(sessionStatus(["up", "up"])).toBe("up");
    expect(sessionStatus(["up", "down"])).toBe("down");
    expect(sessionStatus(["up", "keep"])).toBe("keep");
    expect(sessionStatus([])).toBe("keep");
  });

  test("going up needs every planned set logged up", () => {
    expect(sessionStatus(["up"], 3)).toBe("keep");
    expect(sessionStatus(["up", "up", "up"], 3)).toBe("up");
    expect(sessionStatus(["up", "up", "up", "up"], 3)).toBe("up");
    expect(sessionStatus(["down"], 3)).toBe("down");
  });

  test("next load moves one available step, and stays put at either end", () => {
    expect(nextLoad(dumbbells, 10, "up")).toBe(12);
    expect(nextLoad(dumbbells, 10, "down")).toBe(8);
    expect(nextLoad(dumbbells, 10, "keep")).toBe(10);
    expect(nextLoad(dumbbells, 30, "up")).toBe(30);
    expect(nextLoad(dumbbells, 2, "down")).toBe(2);
    expect(nextLoad([], 42, "up")).toBe(42);
  });

  test("steps from a load typed by hand", () => {
    expect(snap(dumbbells, 9)).toBe(8);
    expect(nextLoad(dumbbells, 18, "keep")).toBe(18);
    expect(nextLoad(dumbbells, 18, "up")).toBe(30);
    expect(nextLoad(dumbbells, 18, "down")).toBe(12);
  });
});

describe("garminWeight", () => {
  test("the load times garminCount", () => {
    expect(garminWeight(30, 2)).toBe(60);
    expect(garminWeight(72, 1)).toBe(72);
    expect(garminWeight(2.75, 2)).toBe(5.5);
  });
});

describe("a plate and a dumbbell of the same weight", () => {
  // A loose 10 lb plate (×2) next to the 10 lb dumbbells (×2).
  const withPlate10 = [...items, { id: 90, kind: "plate" as const, name: "", weight: 10, count: 2, fits: [] }];

  test("stay separate pieces", () => {
    const tens = pool(withPlate10, "pair", null).filter((p) => p.weight === 10);
    expect(tens).toEqual([
      { weight: 10, kind: "dumbbell", uses: 1 },
      { weight: 10, kind: "plate", uses: 1 },
    ]);
    // One 10 lb dumbbell per hand, never two.
    expect(buildOptions(withPlate10, "pair", null, ["dumbbell"]).some((o) => o.pieces.join() === "10,10")).toBe(false);
    // The plate still builds on its own.
    expect(buildFor(buildOptions(withPlate10, "stack", null, ["plate"]), 10)).toEqual([10]);
  });

  test("a build of either kind is that kind", () => {
    expect(kindsOf(withPlate10, "stack", null, [10]).sort()).toEqual(["dumbbell", "plate"]);
    // Three 10s need both kinds: a mixed build (made by hand) is both.
    expect(kindsOf(withPlate10, "stack", null, [10, 10, 10]).sort()).toEqual(["dumbbell", "plate"]);
    expect(kindsOf(withPlate10, "stack", null, [10, 8])).toEqual(["dumbbell"]);
  });
});

describe("builds known only by their load", () => {
  test("step with the kind that comes closest", () => {
    expect(kindsNear(items, "pair", null, 12)).toEqual(["dumbbell"]);
    expect(kindsNear(items, "stack", null, 5.5)).toEqual(["plate"]);
    expect(kindsNear(items, "stack", null, 44)).toEqual(["dumbbell"]); // 30 + 12 + 2: a tie goes to dumbbells
    expect(kindsNear(items, "balanced", BAR, 60)).toEqual(["plate"]);
  });

  test("canBuild checks what's owned", () => {
    expect(canBuild(items, "balanced", BAR, [44, 22])).toBe(true);
    expect(canBuild(items, "balanced", BAR, [44, 44])).toBe(false);
    expect(canBuild(items, "balanced", BAR, [5])).toBe(false); // a dumbbell-handle plate
    expect(canBuild(items, "pair", DB_HANDLE, [5])).toBe(true);
  });
});
