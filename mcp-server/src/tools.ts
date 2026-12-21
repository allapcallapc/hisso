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
  holding: z
    .enum(['balanced', 'stack', 'pair'])
    .optional()
    .describe(
      'How the weight is held: "balanced" = one handle with the same plates on both ends (barbell lifts); "pair" = the same build in each hand (two dumbbells, or two loaded dumbbell handles); "stack" = anything held as one weight (one dumbbell, 10 + 8 together, a goblet with all the weight on one end, a plate on the chest, bodyweight). Default: balanced with a handle, else stack.',
    ),
  equipmentId: z.number().int().nullable().optional().describe('Id of the handle it\'s lifted on (a list_equipment item of kind "handle"); null for none (fixed dumbbells, plates held, bodyweight).'),
  garminCount: z.union([z.literal(1), z.literal(2)]).optional().describe('The Garmin number is the load (one hand for a pair) times this: 2 only if the Garmin wants both dumbbells added. Default 1.'),
  startWeight: weight.nullable().optional().describe('Load to suggest before there is any history (one hand for a pair, everything otherwise).'),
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
      description:
        'Lists every physical piece the user owns, from which each set is built: handles (barbell, dumbbell handles: name, weight, count), plates (weight, count of plates - not pairs - and fits = the handle ids they go on, [] = any) and fixed dumbbells (weight, count).',
      annotations: { readOnlyHint: true },
    },
    () => run(() => client.listEquipment()),
  );

  server.registerTool(
    'save_equipment',
    {
      title: 'Add or update equipment',
      description:
        'Adds one kind of piece the user owns, or replaces it when id is given: a "handle" (a bar or dumbbell handle; needs a name), a "plate" (one plate weight) or a "dumbbell" (one fixed dumbbell weight). count = how many pieces (plates: every plate, so a pair is 2). All weights in lb.',
      inputSchema: {
        id: z.number().int().optional().describe('Item to replace; omit to add new.'),
        kind: z.enum(['handle', 'plate', 'dumbbell']),
        name: z.string().max(100).optional().describe('Handles only, e.g. "Barbell".'),
        weight: weight.describe('One piece\'s weight (a handle\'s empty weight).'),
        count: z.number().int().min(1).max(50).optional().describe('How many (default 1).'),
        fits: z
          .array(z.number().int())
          .optional()
          .describe('Plates only: ids of the handles it goes on (e.g. a dumbbell\'s own small plates); [] or omitted = every handle, and loose.'),
      },
    },
    ({ id, ...input }) => run(() => client.saveEquipment(input, id)),
  );

  server.registerTool(
    'delete_equipment',
    {
      title: 'Delete equipment',
      description: 'Deletes an equipment item. Exercises and logged sets on a deleted handle are kept, without the handle.',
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
        'Adds a workout copied from Garmin Connect (e.g. from a screenshot), or replaces an existing one (all its exercises) when id is given. Keep names exactly as in Garmin. Logged history is keyed by exercise name, so it survives replacing a workout. Call list_equipment first to set equipmentId (a handle) and pick each exercise\'s holding.',
      inputSchema: {
        id: z.number().int().optional().describe('Workout to replace; omit to add new.'),
        name: z.string().min(1).max(100).describe('Workout name as in Garmin, e.g. "Upper A".'),
        position: z.number().int().optional().describe('Order in its rotation (lower comes first).'),
        rotation: z
          .string()
          .max(100)
          .optional()
          .describe(
            'The rotation it belongs to, e.g. "Upper" or "Lower": each rotation has its own next workout, so rotations can be done in any order (e.g. lower, upper, upper). Use the same spelling for every workout of a rotation (see list_workouts). Once any workout has a rotation, one with none ("") is outside the rotations: startable any time, never suggested as next. Omit to keep the current rotation (none for a new workout); "" removes it.',
          ),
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
        'Gets a workout with the suggestion for each exercise (load, the number to type on the Garmin, and how to build it: holding, handleId and pieces - one end for balanced and a pair on handles, one hand for a pair of dumbbells, everything for a stack) and what was done last time. Without workoutId, returns the next workout of the given rotation (e.g. "Upper"; see list_workouts for each workout\'s rotation), Once any workout has a rotation, rotation is required without workoutId (a workout with none is never next).',
      inputSchema: {
        workoutId: z.number().int().optional(),
        rotation: z.string().min(1).max(100).optional().describe('Without workoutId: the rotation to get the next workout of.'),
      },
      annotations: { readOnlyHint: true },
    },
    ({ workoutId, rotation }) =>
      run(async () => {
        // Without a rotation, the backend treats every workout as one
        // rotation - right only while no workout has one (as the app does).
        if (workoutId === undefined && rotation === undefined) {
          const rotations = [...new Set((await client.listWorkouts()).map((w) => w.rotation).filter(Boolean))];
          if (rotations.length > 0) {
            throw new Error(
              `Each rotation has its own next workout: pass rotation, one of ${rotations.map((r) => JSON.stringify(r)).join(', ')}.`,
            );
          }
        }
        return client.getPlan(workoutId, rotation);
      }),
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
        'Gets the logged sessions of one exercise, newest first: per set, the load, how it was built (holding, handle, pieces) and a status ("up" = ready to go up, "keep", "down" = too heavy). Use it to review progress or spot a stalled lift.',
      inputSchema: {
        exercise: z.string().min(1).max(100),
        limit: z.number().int().min(1).max(500).optional().describe('Max sessions (default 50).'),
      },
      annotations: { readOnlyHint: true },
    },
    ({ exercise, limit }) => run(() => client.getHistory(exercise, limit)),
  );
}
