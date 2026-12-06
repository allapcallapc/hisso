// Parses request bodies into clean values, or a user-facing error.
import type { EquipmentKind, PlatePair, SetStatus } from "./loads";

export type Parsed<T> = { ok: true; value: T } | { ok: false; error: string };

const ok = <T>(value: T): Parsed<T> => ({ ok: true, value });
const fail = <T>(error: string): Parsed<T> => ({ ok: false, error });

const KINDS: readonly EquipmentKind[] = ["barbell", "weights", "bodyweight"];
const STATUSES: readonly SetStatus[] = ["up", "keep", "down"];
export const MAX_NAME_LENGTH = 100;
const MAX_TEXT_LENGTH = 1000;

type Obj = Record<string, unknown>;
const isObj = (v: unknown): v is Obj => typeof v === "object" && v !== null && !Array.isArray(v);
const isWeight = (v: unknown): v is number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= 2000;

export function parseName(raw: unknown, label = "Name"): Parsed<string> {
  const name = typeof raw === "string" ? raw.trim() : "";
  if (!name) return fail(`${label} must not be empty.`);
  if (name.length > MAX_NAME_LENGTH) {
    return fail(`${label} must be at most ${MAX_NAME_LENGTH} characters.`);
  }
  return ok(name);
}

function parseText(raw: unknown, label: string): Parsed<string> {
  if (raw === undefined || raw === null) return ok("");
  if (typeof raw !== "string") return fail(`${label} must be text.`);
  if (raw.length > MAX_TEXT_LENGTH) return fail(`${label} is too long.`);
  return ok(raw.trim());
}

/** Schemes that run code or reach local files rather than open an app. */
const BLOCKED_LINK_SCHEMES = ["javascript", "vbscript", "data", "file", "content", "blob"];

/**
 * Any absolute URL (https:, or an app's own scheme); "" = none, and
 * null = not given (an update then keeps the stored link).
 */
function parseLink(raw: unknown): Parsed<string | null> {
  if (raw === undefined || raw === null) return ok(null);
  const text = parseText(raw, "link");
  if (!text.ok || text.value === "") return text;
  const scheme = /^([a-z][a-z0-9+.-]*):\S+$/i.exec(text.value)?.[1].toLowerCase();
  if (!scheme) return fail("link must be a URL, e.g. https://... or an app link like myapp://...");
  if (BLOCKED_LINK_SCHEMES.includes(scheme)) return fail(`link can't be a ${scheme}: URL.`);
  return text;
}

export interface EquipmentInput {
  name: string;
  kind: EquipmentKind;
  barWeight: number | null;
  plates: PlatePair[];
  weights: number[];
}

export function parseEquipment(body: unknown): Parsed<EquipmentInput> {
  if (!isObj(body)) return fail("Body must be a JSON object.");
  const name = parseName(body.name);
  if (!name.ok) return name;
  const kind = body.kind;
  if (typeof kind !== "string" || !(KINDS as string[]).includes(kind)) {
    return fail(`kind must be one of: ${KINDS.join(", ")}.`);
  }
  const value: EquipmentInput = {
    name: name.value,
    kind: kind as EquipmentKind,
    barWeight: null,
    plates: [],
    weights: [],
  };
  if (kind === "barbell") {
    if (!isWeight(body.barWeight)) return fail("barWeight must be a weight in lb.");
    value.barWeight = body.barWeight;
    const plates = body.plates ?? [];
    if (!Array.isArray(plates)) return fail("plates must be a list of {weight, pairs}.");
    for (const p of plates) {
      if (!isObj(p) || !isWeight(p.weight) || p.weight === 0) {
        return fail("Each plate needs a weight above 0.");
      }
      if (typeof p.pairs !== "number" || !Number.isInteger(p.pairs) || p.pairs < 1 || p.pairs > 20) {
        return fail("Each plate needs a whole number of pairs (1-20).");
      }
      value.plates.push({ weight: p.weight, pairs: p.pairs });
    }
  }
  if (kind === "weights") {
    const weights = body.weights;
    if (!Array.isArray(weights) || weights.length === 0) {
      return fail("weights must be a non-empty list of weights in lb.");
    }
    if (weights.length > 200 || !weights.every((w) => isWeight(w) && w > 0)) {
      return fail("Every weight must be above 0.");
    }
    value.weights = [...new Set(weights as number[])].sort((a, b) => a - b);
  }
  return ok(value);
}

export interface ExerciseInput {
  name: string;
  sets: number;
  targetReps: string;
  notes: string;
  rest: string;
  equipmentId: number | null;
  garminCount: number;
  startWeight: number | null;
}

export interface WorkoutInput {
  name: string;
  position: number;
  notes: string;
  /** null = not given: a new workout gets none, an update keeps its link. */
  link: string | null;
  exercises: ExerciseInput[];
}

function parseExercise(raw: unknown, index: number): Parsed<ExerciseInput> {
  const at = `Exercise ${index + 1}`;
  if (!isObj(raw)) return fail(`${at} must be an object.`);
  const name = parseName(raw.name, `${at} name`);
  if (!name.ok) return name;
  const sets = raw.sets ?? 3;
  if (typeof sets !== "number" || !Number.isInteger(sets) || sets < 1 || sets > 20) {
    return fail(`${at}: sets must be a whole number from 1 to 20.`);
  }
  const targetReps = parseText(raw.targetReps, `${at} targetReps`);
  if (!targetReps.ok) return targetReps;
  const notes = parseText(raw.notes, `${at} notes`);
  if (!notes.ok) return notes;
  const rest = parseText(raw.rest, `${at} rest`);
  if (!rest.ok) return rest;
  const equipmentId = raw.equipmentId ?? null;
  if (equipmentId !== null && (typeof equipmentId !== "number" || !Number.isInteger(equipmentId))) {
    return fail(`${at}: equipmentId must be an equipment id or null.`);
  }
  const garminCount = raw.garminCount ?? 1;
  if (garminCount !== 1 && garminCount !== 2) return fail(`${at}: garminCount must be 1 or 2.`);
  const startWeight = raw.startWeight ?? null;
  if (startWeight !== null && !isWeight(startWeight)) {
    return fail(`${at}: startWeight must be a weight in lb or null.`);
  }
  return ok({
    name: name.value,
    sets,
    targetReps: targetReps.value,
    notes: notes.value,
    rest: rest.value,
    equipmentId: equipmentId as number | null,
    garminCount,
    startWeight: startWeight as number | null,
  });
}

export function parseWorkout(body: unknown): Parsed<WorkoutInput> {
  if (!isObj(body)) return fail("Body must be a JSON object.");
  const name = parseName(body.name);
  if (!name.ok) return name;
  const position = body.position ?? 0;
  if (typeof position !== "number" || !Number.isInteger(position)) {
    return fail("position must be a whole number.");
  }
  const notes = parseText(body.notes, "notes");
  if (!notes.ok) return notes;
  const link = parseLink(body.link);
  if (!link.ok) return link;
  if (!Array.isArray(body.exercises)) return fail("exercises must be a list.");
  if (body.exercises.length > 50) return fail("At most 50 exercises per workout.");
  const exercises: ExerciseInput[] = [];
  for (const [i, raw] of body.exercises.entries()) {
    const parsed = parseExercise(raw, i);
    if (!parsed.ok) return parsed;
    exercises.push(parsed.value);
  }
  return ok({ name: name.value, position, notes: notes.value, link: link.value, exercises });
}

export interface SetInput {
  exerciseName: string;
  setNumber: number;
  load: number;
  status: SetStatus;
  equipmentId: number | null;
}

export function parseSet(body: unknown): Parsed<SetInput> {
  if (!isObj(body)) return fail("Body must be a JSON object.");
  const name = parseName(body.exerciseName, "exerciseName");
  if (!name.ok) return name;
  const setNumber = body.setNumber;
  if (typeof setNumber !== "number" || !Number.isInteger(setNumber) || setNumber < 1 || setNumber > 50) {
    return fail("setNumber must be a whole number from 1.");
  }
  if (!isWeight(body.load)) return fail("load must be a weight in lb.");
  const status = body.status;
  if (typeof status !== "string" || !(STATUSES as string[]).includes(status)) {
    return fail(`status must be one of: ${STATUSES.join(", ")}.`);
  }
  const equipmentId = body.equipmentId ?? null;
  if (equipmentId !== null && (typeof equipmentId !== "number" || !Number.isInteger(equipmentId) || equipmentId < 1)) {
    return fail("equipmentId must be an equipment id, or null.");
  }
  return ok({
    exerciseName: name.value,
    setNumber,
    load: body.load,
    status: status as SetStatus,
    equipmentId,
  });
}

/** A positive integer route param, or null. */
export function parseId(raw: string | undefined): number | null {
  if (!raw || !/^\d{1,12}$/.test(raw)) return null;
  const id = Number(raw);
  return id > 0 ? id : null;
}
