import type { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import type { CallToolResult } from '@modelcontextprotocol/sdk/types.js';
import { z } from 'zod';

import { HissoApiError, type HissoClient } from './client.js';

function textResult(data: unknown): CallToolResult {
  return { content: [{ type: 'text', text: JSON.stringify(data, null, 2) }] };
}

function errorResult(error: unknown): CallToolResult {
  const message = error instanceof HissoApiError ? `${error.message} (HTTP ${error.status})` : String(error);
  return { content: [{ type: 'text', text: message }], isError: true };
}

/**
 * Registers every Hisso tool on `server`, backed by `client` (a thin REST
 * wrapper around the Cloudflare Worker backend - see client.ts). Mirrors
 * lib/services/exercise_service.dart's surface.
 */
export function registerHissoTools(server: McpServer, client: HissoClient): void {
  server.registerTool(
    'list_exercises',
    {
      title: 'List exercises',
      description: 'Lists every exercise tracked in Hisso, sorted by name.',
      annotations: { readOnlyHint: true },
    },
    async (): Promise<CallToolResult> => {
      try {
        return textResult(await client.listExercises());
      } catch (error) {
        return errorResult(error);
      }
    },
  );

  server.registerTool(
    'add_exercise',
    {
      title: 'Add exercise',
      description: 'Adds a new exercise to track, e.g. "Bench press". Returns it with its new id.',
      inputSchema: {
        name: z.string().min(1).max(100).describe('Exercise name, e.g. "Bench press".'),
      },
    },
    async ({ name }): Promise<CallToolResult> => {
      try {
        return textResult(await client.addExercise(name));
      } catch (error) {
        return errorResult(error);
      }
    },
  );
}
