import type { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import type { CallToolResult } from '@modelcontextprotocol/sdk/types.js';
import { z } from 'zod';

import { HissoApiError, type HissoClient } from './client.js';

function textResult(data: unknown): CallToolResult {
  return { content: [{ type: 'text', text: JSON.stringify(data ?? { ok: true }, null, 2) }] };
}

function errorResult(error: unknown): CallToolResult {
  const message = error instanceof HissoApiError ? `${error.message} (HTTP ${error.status})` : String(error);
  return { content: [{ type: 'text', text: message }], isError: true };
}

async function run(fn: () => Promise<unknown>): Promise<CallToolResult> {
  try {
    return textResult(await fn());
  } catch (error) {
    return errorResult(error);
  }
}

const weight = z.number().min(0).max(2000);

const exerciseSchema = z.object({
  name: z.string().min(1).max(100).describe('Exercise name exactly as in Garmin Connect, e.g. "Barbell Back Squat". History is matched by this name.'),
  sets: z.number().int().min(1).max(20).optional().describe('Number of sets (default 3).'),
  targetReps: z.string().max(1000).optional().describe('Target reps as written in Garmin, e.g. "8-12", "10" or "45s".'),
  notes: z.string().max(1000).optional().describe('The Garmin step notes.'),
  rest: z.string().max(1000).optional().describe('Rest between sets, e.g. "90s".'),
  equipmentId: z.number().int().nullable().optional().describe('Id of the equipment used (see list_equipment); null for none.'),
  garminCount: z.union([z.literal(1), z.literal(2)]).optional().describe('For dumbbells: 1 if the Garmin gets one dumbbell\'s weight, 2 if both added. Default 1. With 2, the two dumbbells may differ by one weight (e.g. 25 + 27.5), so progression steps one dumbbell at a time.'),
  startWeight: weight.nullable().optional().describe('Load (one implement, or barbell total) to suggest before there is any history.'),
});

/**
 * Registers every Hisso tool on `server`, backed by `client` (a thin REST
 * wrapper around the Cloudflare Worker backend - see client.ts).
 */
export function registerHissoTools(server: McpServer, client: HissoClient): void {
  server.registerTool(
    'list_equipment',
    {
      title: 'List equipment',
      description: 'Lists the equipment the user owns: barbells (bar weight + plate pairs), sets of weights (e.g. dumbbells) and bodyweight items.',
      annotations: { readOnlyHint: true },
    },
    () => run(() => client.listEquipment()),
  );

  server.registerTool(
    'save_equipment',
    {
      title: 'Add or update equipment',
      description:
        'Adds a piece of equipment, or replaces it when id is given. kind "barbell" needs barWeight and plates (pairs owned per plate weight); kind "weights" needs every weight available for ONE implement (e.g. one dumbbell); "bodyweight" needs nothing. All weights in lb.',
      inputSchema: {
        id: z.number().int().optional().describe('Equipment to replace; omit to add new.'),
        name: z.string().min(1).max(100),
        kind: z.enum(['barbell', 'weights', 'bodyweight']),
        barWeight: weight.nullable().optional(),
        plates: z.array(z.object({ weight: weight, pairs: z.number().int().min(1).max(20) })).optional(),
        weights: z.array(weight).optional(),
      },
    },
    ({ id, ...input }) => run(() => client.saveEquipment(input, id)),
  );

  server.registerTool(
    'delete_equipment',
    {
      title: 'Delete equipment',
      description: 'Deletes a piece of equipment. Exercises using it are kept but lose their equipment.',
      inputSchema: { id: z.number().int() },
      annotations: { destructiveHint: true },
    },
    ({ id }) => run(() => client.deleteEquipment(id)),
  );

  server.registerTool(
    'list_workouts',
    {
      title: 'List workouts',
      description: 'Lists every workout with its exercises, in rotation order. These mirror the user\'s Garmin Connect workouts.',
      annotations: { readOnlyHint: true },
    },
    () => run(() => client.listWorkouts()),
  );

  server.registerTool(
    'save_workout',
    {
      title: 'Add or update a workout',
      description:
        'Adds a workout copied from Garmin Connect (e.g. from a screenshot), or replaces an existing one (all its exercises) when id is given. Keep names exactly as in Garmin. Logged history is keyed by exercise name, so it survives replacing a workout. Call list_equipment first to set equipmentId.',
      inputSchema: {
        id: z.number().int().optional().describe('Workout to replace; omit to add new.'),
        name: z.string().min(1).max(100).describe('Workout name as in Garmin, e.g. "Upper A".'),
        position: z.number().int().optional().describe('Order in the rotation (lower comes first).'),
        notes: z.string().max(1000).optional(),
        link: z
          .string()
          .max(1000)
          .optional()
          .describe(
            'A URL that opens this workout in another app or site, shown as a button in the app: e.g. the workout\'s Garmin Connect page (https://connect.garmin.com/modern/workout/<id>) or any app\'s own link (myapp://...). Ask the user for it; never guess an id. Omit to keep the current link (none for a new workout); "" removes it.',
          ),
        exercises: z.array(exerciseSchema).max(50).describe('Steps in Garmin order.'),
      },
    },
    ({ id, ...input }) => run(() => client.saveWorkout(input, id)),
  );

  server.registerTool(
    'delete_workout',
    {
      title: 'Delete a workout',
      description: 'Deletes a workout. Its logged sessions stay in the history.',
      inputSchema: { id: z.number().int() },
      annotations: { destructiveHint: true },
    },
    ({ id }) => run(() => client.deleteWorkout(id)),
  );

  server.registerTool(
    'get_workout_plan',
    {
      title: 'Get a workout plan',
      description:
        'Gets a workout with the suggested load for each exercise (the number to type on the Garmin, and plates per side for a barbell) and what was done last time. Without workoutId, returns the next workout in the rotation.',
      inputSchema: { workoutId: z.number().int().optional() },
      annotations: { readOnlyHint: true },
    },
    ({ workoutId }) => run(() => client.getPlan(workoutId)),
  );

  server.registerTool(
    'list_logged_exercises',
    {
      title: 'List logged exercises',
      description: 'Lists every exercise that has logged sets, with its last date and number of sessions.',
      annotations: { readOnlyHint: true },
    },
    () => run(() => client.listLoggedExercises()),
  );

  server.registerTool(
    'get_exercise_history',
    {
      title: 'Get exercise history',
      description:
        'Gets the logged sessions of one exercise, newest first: per set, the load and a status ("up" = ready to go up, "keep", "down" = too heavy). The load is the barbell total or ONE dumbbell; for a pair of dumbbells that did not match it is their average (26.25 = 25 + 27.5). Use it to review progress or spot a stalled lift.',
      inputSchema: {
        exercise: z.string().min(1).max(100),
        limit: z.number().int().min(1).max(500).optional().describe('Max sessions (default 50).'),
      },
      annotations: { readOnlyHint: true },
    },
    ({ exercise, limit }) => run(() => client.getHistory(exercise, limit)),
  );
}
