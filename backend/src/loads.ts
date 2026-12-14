// Pure load math: what the user can build out of the pieces they own,
// how to build a given load, and the next weight to suggest. No I/O here,
// so it's unit-tested directly (test/loads.test.ts). lib/utils/loads.dart
// is the app's copy of the build math: keep the two in step.

/** A handle (bar, dumbbell handle), a plate, or a fixed dumbbell. */
export type ItemKind = "handle" | "plate" | "dumbbell";

/** One kind of physical piece the user owns. */
export interface Item {
  id: number;
  kind: ItemKind;
  /** Handles only ('' otherwise). */
  name: string;
  /** One piece's weight, in lb. */
  weight: number;
  /** How many of it (plates: every plate, not pairs). */
  count: number;
  /** Plates only: the handles it goes on; [] = every handle, and loose. */
  fits: number[];
}

/**
 * How a set holds its weight:
 * - balanced: one handle, the same plates on both ends (a barbell);
 * - pair: the same build in each hand (two loaded handles, or two dumbbells);
 * - stack: anything held as one weight, in one hand or both hands
 *   together (10 + 8, everything on one end of a handle, a plate on the
 *   chest); empty = bodyweight only.
 */
export type Holding = "balanced" | "stack" | "pair";

export const HOLDINGS: readonly Holding[] = ["balanced", "stack", "pair"];

/**
 * What a set is lifted with. `pieces` (weights, heaviest first) is one end
 * for balanced and for a pair on handles, one hand for a pair without
 * handles, and everything for a stack.
 */
export interface Build {
  holding: Holding;
  handleId: number | null;
  pieces: number[];
}

export type SetStatus = "up" | "keep" | "down";

/** One weight of piece that can go in a build, and how many times. */
export interface PoolPiece {
  weight: number;
  /** A plate and a fixed dumbbell of the same weight are separate pieces. */
  kind: "plate" | "dumbbell";
  /** How many can go in one build (each use takes `perUse` pieces). */
  uses: number;
}

/** A buildable load and the fewest pieces that build it. */
export interface BuildOption {
  load: number;
  pieces: number[];
}

// Plates like 2.5 or 2.75 lb make floating-point sums drift; all math runs
// in hundredths of a pound and converts back at the edges.
const SCALE = 100;
const toUnits = (lb: number) => Math.round(lb * SCALE);
const toLb = (units: number) => units / SCALE;

const heaviestFirst = (pieces: number[]) => [...pieces].sort((a, b) => b - a);

/** The handle a build is on, if it still exists. */
export function handleOf(items: Item[], handleId: number | null): Item | null {
  if (handleId == null) return null;
  return items.find((i) => i.id === handleId && i.kind === "handle") ?? null;
}

/**
 * The build as it can actually be made: an unknown handle means none, and
 * "balanced" needs a handle (without one it's a stack).
 */
export function normalize(items: Item[], holding: Holding, handleId: number | null): { holding: Holding; handleId: number | null } {
  const handle = handleOf(items, handleId);
  return { holding: holding === "balanced" && !handle ? "stack" : holding, handleId: handle?.id ?? null };
}

/** How many pieces each piece in the build takes: both ends, both hands. */
export function perUse(holding: Holding, hasHandle: boolean): number {
  if (holding === "balanced") return 2;
  if (holding === "pair") return hasHandle ? 4 : 2;
  return 1;
}

/**
 * Every weight of piece the build can take, heaviest first: plates that
 * fit the handle; with no handle, fixed dumbbells and plates that fit
 * anything. `kinds` keeps only those kinds (the −/+ stepper stays with
 * the kind of piece already in use: dumbbells don't turn into plates).
 */
export function pool(
  items: Item[],
  holding: Holding,
  handleId: number | null,
  kinds?: readonly ("plate" | "dumbbell")[],
): PoolPiece[] {
  const handle = handleOf(items, handleId);
  const per = perUse(holding, handle != null);
  const byKey = new Map<string, PoolPiece>();
  for (const item of items) {
    if (item.weight <= 0 || item.kind === "handle") continue;
    const fits = handle
      ? item.kind === "plate" && (item.fits.length === 0 || item.fits.includes(handle.id))
      : item.kind === "dumbbell" || item.fits.length === 0;
    if (!fits) continue;
    const key = `${item.kind}:${toUnits(item.weight)}`;
    const entry = byKey.get(key) ?? { weight: item.weight, kind: item.kind, uses: 0 };
    entry.uses += Math.floor(item.count / per);
    byKey.set(key, entry);
  }
  return [...byKey.values()]
    .filter((p) => p.uses > 0 && (!kinds || kinds.length === 0 || kinds.includes(p.kind)))
    .sort((a, b) => b.weight - a.weight || (a.kind === "dumbbell" ? -1 : 1));
}

/** Whether `pieces` fit in `entries` (each weight no more than its uses). */
function covers(entries: PoolPiece[], pieces: number[]): boolean {
  const need = new Map<number, number>();
  for (const w of pieces) need.set(toUnits(w), (need.get(toUnits(w)) ?? 0) + 1);
  for (const [w, n] of need) {
    const have = entries.filter((p) => toUnits(p.weight) === w).reduce((a, p) => a + p.uses, 0);
    if (have < n) return false;
  }
  return true;
}

/** Whether `pieces` can still be built from what's owned, held this way. */
export function canBuild(items: Item[], holding: Holding, handleId: number | null, pieces: number[]): boolean {
  const norm = normalize(items, holding, handleId);
  return covers(pool(items, norm.holding, norm.handleId), pieces);
}

/**
 * Which kinds of piece `pieces` are: the kinds that can build them alone
 * (a 5 can be a plate or a dumbbell), else every kind any of them is.
 */
export function kindsOf(items: Item[], holding: Holding, handleId: number | null, pieces: number[]): ("plate" | "dumbbell")[] {
  if (pieces.length === 0) return [];
  const alone = (["dumbbell", "plate"] as const).filter((k) => covers(pool(items, holding, handleId, [k]), pieces));
  if (alone.length > 0) return [...alone];
  const all = pool(items, holding, handleId);
  const kinds = new Set<"plate" | "dumbbell">();
  for (const w of pieces) for (const p of all) if (toUnits(p.weight) === toUnits(w)) kinds.add(p.kind);
  return [...kinds];
}

/**
 * The kind of piece to step with when only a load is known (typed by
 * hand, or logged before builds): the kind that comes closest to it,
 * dumbbells on a tie. [] when nothing can be built.
 */
export function kindsNear(items: Item[], holding: Holding, handleId: number | null, load: number): ("plate" | "dumbbell")[] {
  let best: { kind: "plate" | "dumbbell"; distance: number } | null = null;
  for (const kind of ["dumbbell", "plate"] as const) {
    if (pool(items, holding, handleId, [kind]).length === 0) continue;
    const options = buildOptions(items, holding, handleId, [kind]);
    const distance = Math.min(...options.map((o) => Math.abs(toUnits(o.load) - toUnits(load))));
    if (!best || distance < best.distance) best = { kind, distance };
  }
  return best ? [best.kind] : [];
}

/** The load a build makes: one hand for a pair, everything otherwise. */
export function loadOf(items: Item[], build: Build): number {
  const handle = handleOf(items, build.handleId);
  const h = toUnits(handle?.weight ?? 0);
  const sum = build.pieces.reduce((a, w) => a + toUnits(w), 0);
  if (build.holding === "stack") return toLb(h + sum);
  if (build.holding === "pair" && !handle) return toLb(sum);
  return toLb(h + 2 * sum);
}

/**
 * Every load the build can make, ascending, each with the fewest pieces
 * that make it (heaviest first). Bounded knapsack over piece sums; a home
 * gym's inventory keeps this tiny. A pair needs something in each hand.
 * Never mixes fixed dumbbells and plates (an 18 is 10 + 8, not 11 + 5 + 2).
 */
export function buildOptions(
  items: Item[],
  holding: Holding,
  handleId: number | null,
  kinds?: readonly ("plate" | "dumbbell")[],
): BuildOption[] {
  const norm = normalize(items, holding, handleId);
  const wanted = kinds && kinds.length > 0 ? kinds : (["plate", "dumbbell"] as const);
  if (wanted.length > 1) {
    const byLoad = new Map<number, BuildOption>();
    for (const kind of wanted) {
      for (const option of buildOptions(items, norm.holding, norm.handleId, [kind])) {
        const existing = byLoad.get(toUnits(option.load));
        if (!existing || existing.pieces.length > option.pieces.length) byLoad.set(toUnits(option.load), option);
      }
    }
    return [...byLoad.values()].sort((a, b) => a.load - b.load);
  }
  const best = new Map<number, number[]>([[0, []]]);
  for (const piece of pool(items, norm.holding, norm.handleId, wanted)) {
    const w = toUnits(piece.weight);
    for (const [sum, used] of [...best.entries()]) {
      let next = sum;
      let stack = used;
      for (let n = 1; n <= Math.min(piece.uses, 50); n++) {
        next += w;
        stack = [...stack, piece.weight];
        const existing = best.get(next);
        if (!existing || existing.length > stack.length) best.set(next, stack);
      }
    }
  }
  const noHandlePair = norm.holding === "pair" && norm.handleId == null;
  return [...best.values()]
    .filter((pieces) => !(noHandlePair && pieces.length === 0))
    .map((pieces) => ({ load: loadOf(items, { ...norm, pieces }), pieces: heaviestFirst(pieces) }))
    .sort((a, b) => a.load - b.load);
}

/** The fewest pieces that build exactly `load`, or null. */
export function buildFor(options: BuildOption[], load: number): number[] | null {
  return options.find((o) => toUnits(o.load) === toUnits(load))?.pieces ?? null;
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
 * direction of the session's status (the smallest step the pieces
 * allow). Stays put at either end of the range.
 */
export function nextLoad(loads: number[], lastLoad: number, status: SetStatus): number {
  // Steps from the exact weight lifted, which may not be one the pieces
  // build (typed by hand): "keep" keeps it as is, "up"/"down" go to the
  // nearest buildable load beyond it.
  const last = toUnits(lastLoad);
  if (status === "up") return loads.find((l) => toUnits(l) > last) ?? lastLoad;
  if (status === "down") return [...loads].reverse().find((l) => toUnits(l) < last) ?? lastLoad;
  return lastLoad;
}

/** The number to type on the Garmin: the load (one hand for a pair) times garminCount. */
export function garminWeight(load: number, garminCount: number): number {
  return toLb(toUnits(load) * garminCount);
}
