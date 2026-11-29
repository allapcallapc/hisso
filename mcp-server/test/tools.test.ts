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

  beforeEach(async () => {
    client = await connect((async (url: string | URL, init?: RequestInit) => {
      const method = init?.method ?? 'GET';
      if (new URL(String(url)).pathname !== '/exercises') return new Response('not found', { status: 404 });
      if (method === 'POST') {
        const { name } = JSON.parse((init?.body as string) ?? '{}') as { name: string };
        return jsonResponse({ id: 2, name }, 201);
      }
      return jsonResponse([{ id: 1, name: 'Squat' }]);
    }) as unknown as typeof fetch);
  });

  it('exposes list_exercises and add_exercise', async () => {
    const { tools } = await client.listTools();
    expect(tools.map((t) => t.name).sort()).toEqual(['add_exercise', 'list_exercises']);
  });

  it('list_exercises returns the backend rows', async () => {
    const result = await client.callTool({ name: 'list_exercises', arguments: {} });
    expect(result.isError).toBeFalsy();
    expect(JSON.parse(textOf(result))).toEqual([{ id: 1, name: 'Squat' }]);
  });

  it('add_exercise returns the created row', async () => {
    const result = await client.callTool({ name: 'add_exercise', arguments: { name: 'Deadlift' } });
    expect(result.isError).toBeFalsy();
    expect(JSON.parse(textOf(result))).toEqual({ id: 2, name: 'Deadlift' });
  });

  it('add_exercise rejects an empty name before reaching the backend', async () => {
    const result = await client.callTool({ name: 'add_exercise', arguments: { name: '' } });
    expect(result.isError).toBe(true);
  });

  it('turns backend errors into tool errors', async () => {
    const failing = await connect((async () => jsonResponse({ error: 'Unauthorized' }, 401)) as unknown as typeof fetch);
    const result = await failing.callTool({ name: 'list_exercises', arguments: {} });
    expect(result.isError).toBe(true);
    expect(textOf(result)).toBe('Unauthorized (HTTP 401)');
  });

  it('reports non-API errors as plain text', async () => {
    const failing = await connect((async () => {
      throw new Error('network down');
    }) as unknown as typeof fetch);
    const result = await failing.callTool({ name: 'add_exercise', arguments: { name: 'X' } });
    expect(result.isError).toBe(true);
    expect(textOf(result)).toContain('network down');
  });
});
