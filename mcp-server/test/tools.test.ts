import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { beforeEach, describe, expect, it } from 'vitest';

import { HissoClient } from '../src/client.js';
import { registerHissoTools } from '../src/tools.js';

/// End-to-end tool tests: a real MCP Client and Server over an in-memory
/// transport pair, with only the HTTP layer (fetch) faked - exercises the
/// real tools/call JSON-RPC round trip, zod input validation included.

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

function textOf(result: Awaited<ReturnType<Client['callTool']>>): string {
  const content = result.content as Array<{ type: string; text: string }>;
  expect(content[0].type).toBe('text');
  return content[0].text;
}

type Call = { method: string; path: string; body: unknown };

async function connect(fetchImpl: typeof fetch): Promise<Client> {
  const server = new McpServer({ name: 'hisso-test', version: '0.0.0' });
  registerHissoTools(server, new HissoClient({ backendUrl: 'https://hisso-api.example.com', passphrase: 'letmein', fetchImpl }));
  const [clientTransport, serverTransport] = InMemoryTransport.createLinkedPair();
  await server.connect(serverTransport);
  const client = new Client({ name: 'test-client', version: '0.0.0' });
  await client.connect(clientTransport);
  return client;
}

describe('Hisso MCP tools', () => {
  let client: Client;
  let calls: Call[];

  beforeEach(async () => {
    calls = [];
    client = await connect((async (url: string | URL, init?: RequestInit) => {
      const parsed = new URL(String(url));
      const method = init?.method ?? 'GET';
      calls.push({ method, path: parsed.pathname + parsed.search, body: init?.body ? JSON.parse(init.body as string) : undefined });
      if (method === 'DELETE') return new Response(null, { status: 204 });
      if (parsed.pathname === '/plan/next') return jsonResponse({ workout: { id: 1, name: 'Upper A' }, exercises: [] });
      if (method === 'POST' || method === 'PUT') return jsonResponse({ id: 9, ...(JSON.parse(init?.body as string) as object) }, method === 'POST' ? 201 : 200);
      return jsonResponse([]);
    }) as unknown as typeof fetch);
  });

  it('exposes the full tool set', async () => {
    const { tools } = await client.listTools();
    expect(tools.map((t) => t.name).sort()).toEqual([
      'delete_equipment',
      'delete_workout',
      'get_exercise_history',
      'get_workout_plan',
      'list_equipment',
      'list_logged_exercises',
      'list_workouts',
      'save_equipment',
      'save_workout',
    ]);
  });

  it('save_workout creates without id and replaces with one', async () => {
    const exercises = [{ name: 'Bench Press', sets: 3, targetReps: '8-12', equipmentId: 1 }];
    const created = await client.callTool({ name: 'save_workout', arguments: { name: 'Upper A', exercises } });
    expect(created.isError).toBeFalsy();
    expect(JSON.parse(textOf(created))).toMatchObject({ id: 9, name: 'Upper A' });
    await client.callTool({ name: 'save_workout', arguments: { id: 4, name: 'Upper A', exercises } });
    expect(calls.map((c) => `${c.method} ${c.path}`)).toEqual(['POST /workouts', 'PUT /workouts/4']);
    // The id is routed in the path, not sent in the body.
    expect(calls[1].body).toEqual({ name: 'Upper A', exercises });
  });

  it('save_workout passes the workout link through', async () => {
    const link = 'https://connect.garmin.com/modern/workout/123';
    await client.callTool({ name: 'save_workout', arguments: { name: 'Upper A', link, exercises: [] } });
    expect(calls[0].body).toEqual({ name: 'Upper A', link, exercises: [] });
    await client.callTool({ name: 'save_workout', arguments: { id: 4, name: 'Upper A', rotation: 'Upper', exercises: [] } });
    expect(calls[1]).toMatchObject({ method: 'PUT', path: '/workouts/4', body: { name: 'Upper A', rotation: 'Upper', exercises: [] } });
  });

  it('save_equipment rejects an unknown kind before reaching the backend', async () => {
    const result = await client.callTool({ name: 'save_equipment', arguments: { kind: 'kettle', weight: 10 } });
    expect(result.isError).toBe(true);
    expect(calls).toHaveLength(0);
  });

  it('save_equipment and delete tools hit the right routes', async () => {
    await client.callTool({ name: 'save_equipment', arguments: { kind: 'plate', weight: 25, count: 4, fits: [1] } });
    const deleted = await client.callTool({ name: 'delete_equipment', arguments: { id: 2 } });
    await client.callTool({ name: 'delete_workout', arguments: { id: 3 } });
    expect(deleted.isError).toBeFalsy();
    expect(JSON.parse(textOf(deleted))).toEqual({ ok: true });
    expect(calls.map((c) => `${c.method} ${c.path}`)).toEqual(['POST /equipment', 'DELETE /equipment/2', 'DELETE /workouts/3']);
  });

  it('read tools hit the right routes', async () => {
    const plan = await client.callTool({ name: 'get_workout_plan', arguments: {} });
    expect(JSON.parse(textOf(plan))).toMatchObject({ workout: { name: 'Upper A' } });
    await client.callTool({ name: 'get_workout_plan', arguments: { workoutId: 2 } });
    await client.callTool({ name: 'get_workout_plan', arguments: { rotation: 'Lower' } });
    await client.callTool({ name: 'list_equipment', arguments: {} });
    await client.callTool({ name: 'list_workouts', arguments: {} });
    await client.callTool({ name: 'list_logged_exercises', arguments: {} });
    await client.callTool({ name: 'get_exercise_history', arguments: { exercise: 'Squat', limit: 3 } });
    expect(calls.map((c) => c.path)).toEqual([
      '/workouts',
      '/plan/next',
      '/workouts/2/plan',
      '/plan/next?rotation=Lower',
      '/equipment',
      '/workouts',
      '/history/exercises',
      '/history?exercise=Squat&limit=3',
    ]);
  });

  it('turns backend errors into tool errors', async () => {
    const failing = await connect((async () => jsonResponse({ error: 'Unauthorized' }, 401)) as unknown as typeof fetch);
    const result = await failing.callTool({ name: 'list_workouts', arguments: {} });
    expect(result.isError).toBe(true);
    expect(textOf(result)).toBe('Unauthorized (HTTP 401)');
  });

  it('reports non-API errors as plain text', async () => {
    const failing = await connect((async () => {
      throw new Error('network down');
    }) as unknown as typeof fetch);
    const result = await failing.callTool({ name: 'list_equipment', arguments: {} });
    expect(result.isError).toBe(true);
    expect(textOf(result)).toContain('network down');
  });

  it('get_workout_plan asks for a rotation once workouts have them', async () => {
    const workouts = [
      { id: 1, name: 'Lower A', rotation: 'Lower' },
      { id: 2, name: 'Mobility', rotation: '' },
      { id: 3, name: 'Upper A', rotation: 'Upper' },
      { id: 4, name: 'Upper B', rotation: 'Upper' },
    ];
    client = await connect((async (url: string | URL) => {
      calls.push({ method: 'GET', path: new URL(String(url)).pathname, body: undefined });
      return jsonResponse(workouts);
    }) as unknown as typeof fetch);
    const result = await client.callTool({ name: 'get_workout_plan', arguments: {} });
    expect(result.isError).toBe(true);
    expect(textOf(result)).toContain('pass rotation, one of "Lower", "Upper"');
    expect(calls.map((c) => c.path)).toEqual(['/workouts']);
    const empty = await client.callTool({ name: 'get_workout_plan', arguments: { rotation: '' } });
    expect(empty.isError).toBe(true);
  });
});
