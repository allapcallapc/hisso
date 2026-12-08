// Pure load math: which weights the user can actually build with their
// equipment, how to build a barbell load, and the next weight to suggest.
// No I/O here, so it's unit-tested directly (test/loads.test.ts).

export type EquipmentKind = "barbell" | "weights" | "bodyweight";

export interface PlatePair {
  /** Weight of one plate, in lb. */
  weight: number;
  /** How many pairs of this plate the user owns (one plate per side each). */
  pairs: number;
}

export interface Equipment {
  id: number;
  name: string;
  kind: EquipmentKind;
  /** Barbell only: the empty bar's weight. */
  barWeight: number | null;
  /** Barbell only: plates owned, in pairs. */
  plates: PlatePair[];
  /** "weights" only: every weight available for one implement (e.g. one dumbbell). */
  weights: number[];
}

export type SetStatus = "up" | "keep" | "down";

export interface BarbellBuild {
  bar: number;
  /** Plates on each side, heaviest first. */
  perSide: number[];
}

// Plates like 2.5 or 2.75 lb (1.25 kg) make floating-point sums drift; all
// math runs in hundredths of a pound and converts back at the edges.
const SCALE = 100;
const toUnits = (lb: number) => Math.round(lb * SCALE);
const toLb = (units: number) => units / SCALE;

/**
 * Every per-side load buildable from the plate pairs, mapped to the
 * fewest plates that build it (heaviest first). Bounded knapsack over
 * per-side sums; a home gym's plate set keeps this tiny.
 */
function perSideOptions(plates: PlatePair[]): Map<number, number[]> {
  const best = new Map<number, number[]>([[0, []]]);
  const sorted = [...plates]
    .filter((p) => p.weight > 0 && p.pairs > 0)
    .sort((a, b) => b.weight - a.weight);
  for (const plate of sorted) {
    const w = toUnits(plate.weight);
    const snapshot = [...best.entries()];
    for (const [sum, used] of snapshot) {
      let next = sum;
      let stack = used;
      for (let n = 1; n <= Math.floor(plate.pairs); n++) {
        next += w;
        stack = [...stack, plate.weight];
        const existing = best.get(next);
        if (!existing || existing.length > stack.length) {
          best.set(next, stack);
        }
      }
    }
  }
  return best;
}

/** Every total (bar included) the barbell can be loaded to, ascending. */
export function barbellLoads(barWeight: number, plates: PlatePair[]): number[] {
  const bar = toUnits(barWeight);
  return [...perSideOptions(plates).keys()]
    .map((side) => toLb(bar + 2 * side))
    .sort((a, b) => a - b);
}

/** How to build `total` on the bar, or null if it can't be built exactly. */
export function buildBarbell(
  total: number,
  barWeight: number,
  plates: PlatePair[],
): BarbellBuild | null {
  const sideUnits = toUnits(total) - toUnits(barWeight);
  if (sideUnits < 0 || sideUnits % 2 !== 0) return null;
  const perSide = perSideOptions(plates).get(sideUnits / 2);
  return perSide ? { bar: barWeight, perSide } : null;
}

/**
 * Every load this equipment can be set to, ascending. Empty = no weight.
 * `garminCount` 2 (both dumbbells count) adds uneven pairs: see pairLoads.
 */
export function loadsFor(equipment: Equipment | null, garminCount = 1): number[] {
  if (!equipment) return [];
  switch (equipment.kind) {
    case "barbell":
      return barbellLoads(equipment.barWeight ?? 0, equipment.plates);
    case "weights": {
      const weights = [...new Set(equipment.weights.filter((w) => w > 0))].sort((a, b) => a - b);
      return garminCount === 2 ? pairLoads(weights) : weights;
    }
    default:
      return [];
  }
}

/**
 * Loads for a pair of adjustable dumbbells that needn't match: one
 * dumbbell may sit one weight above the other. A pair's load stays "per
 * dumbbell" (so the Garmin number is still load x 2, and older history
 * keeps its meaning): an uneven pair is the average of its two weights,
 * e.g. 25 + 27.5 -> 26.25 (52.5 on the Garmin). So progression steps one
 * dumbbell at a time: 25/25 -> 25/27.5 -> 27.5/27.5. The app shows an
 * uneven pair as "25 + 27.5" (`splitPair` in lib/utils/loads.dart).
 * `weights` = one dumbbell's weights, ascending and distinct.
 */
export function pairLoads(weights: number[]): number[] {
  const loads: number[] = [];
  weights.forEach((w, i) => {
    if (i > 0) loads.push((weights[i - 1] + w) / 2);
    loads.push(w);
  });
  return loads;
}

/** The available load closest to `target` (ties go to the lighter one). */
export function snap(loads: number[], target: number): number {
  if (loads.length === 0) return target;
  let best = loads[0];
  for (const load of loads) {
    if (Math.abs(load - target) < Math.abs(best - target)) best = load;
  }
  return best;
}

/**
 * One status for a whole session of an exercise: any set "down" means go
 * down; going up needs EVERY planned set logged "up" (`plannedSets`), so a
 * session cut short - one set logged "up" out of three - never counts as
 * ready to go up. Anything else keeps the weight.
 */
export function sessionStatus(statuses: SetStatus[], plannedSets = statuses.length): SetStatus {
  if (statuses.length === 0) return "keep";
  if (statuses.some((s) => s === "down")) return "down";
  const ups = statuses.filter((s) => s === "up").length;
  if (ups === statuses.length && ups >= plannedSets) return "up";
  return "keep";
}

/**
 * Next session's load: the last load moved one available step in the
 * direction of the session's status (the smallest step the equipment
 * allows). Stays put at either end of the range.
 */
export function nextLoad(loads: number[], lastLoad: number, status: SetStatus): number {
  // Steps from the exact weight lifted, which may not be one the equipment
  // builds (entered by hand, or lifted with other equipment): "keep" keeps
  // it as is, "up"/"down" go to the nearest buildable load beyond it.
  const last = toUnits(lastLoad);
  if (status === "up") return loads.find((l) => toUnits(l) > last) ?? lastLoad;
  if (status === "down") return [...loads].reverse().find((l) => toUnits(l) < last) ?? lastLoad;
  return lastLoad;
}

/** The number to type on the Garmin for a given load. */
export function garminWeight(
  equipment: Equipment | null,
  load: number,
  garminCount: number,
): number {
  // One implement's weight (or one entered by hand) times how many count.
  // Multiplied before rounding: an uneven pair's load can have three
  // decimals (22 + 24.75 -> 23.375), whose double is exact (46.75).
  if (equipment == null || equipment.kind === "weights") return toLb(toUnits(load * garminCount));
  return load;
}
