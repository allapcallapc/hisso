import { describe, expect, it, vi } from 'vitest';

import { HissoApiError, HissoClient } from '../src/client.js';

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

type Call = { url: string; init?: RequestInit };

function clientWith(respond: (call: Call) => Response, backendUrl = 'https://hisso-api.example.com') {
  const calls: Call[] = [];
  const fetchImpl = vi.fn(async (url: string | URL, init?: RequestInit) => {
    const call = { url: String(url), init };
    calls.push(call);
    return respond(call);
  });
  const client = new HissoClient({ backendUrl, passphrase: 'letmein', fetchImpl: fetchImpl as unknown as typeof fetch });
  return { client, calls };
}

describe('HissoClient', () => {
  it('sends the passphrase as a bearer token and strips a trailing slash', async () => {
    const { client, calls } = clientWith(() => jsonResponse([]), 'https://hisso-api.example.com/');
    await client.listEquipment();
    expect(calls[0].url).toBe('https://hisso-api.example.com/equipment');
    expect((calls[0].init?.headers as Record<string, string>).Authorization).toBe('Bearer letmein');
  });

  it('saveEquipment POSTs without id and PUTs with one', async () => {
    const { client, calls } = clientWith(() => jsonResponse({ id: 1 }));
    await client.saveEquipment({ kind: 'handle', name: 'Bar', weight: 45 });
    await client.saveEquipment({ kind: 'dumbbell', weight: 30, count: 2 }, 7);
    expect(calls.map((c) => `${c.init?.method} ${new URL(c.url).pathname}`)).toEqual([
      'POST /equipment',
      'PUT /equipment/7',
    ]);
    expect(JSON.parse(calls[0].init?.body as string)).toMatchObject({ name: 'Bar', weight: 45 });
  });

  it('saveWorkout POSTs without id and PUTs with one', async () => {
    const { client, calls } = clientWith(() => jsonResponse({ id: 1 }));
    await client.saveWorkout({ name: 'Upper A', exercises: [] });
    await client.saveWorkout({ name: 'Upper A', exercises: [] }, 3);
    expect(calls.map((c) => `${c.init?.method} ${new URL(c.url).pathname}`)).toEqual([
      'POST /workouts',
      'PUT /workouts/3',
    ]);
  });

  it('deletes resolve to undefined on 204', async () => {
    const { client, calls } = clientWith(() => new Response(null, { status: 204 }));
    expect(await client.deleteEquipment(2)).toBeUndefined();
    expect(await client.deleteWorkout(3)).toBeUndefined();
    expect(calls.map((c) => new URL(c.url).pathname)).toEqual(['/equipment/2', '/workouts/3']);
  });

  it('getPlan uses the next-workout route without an id', async () => {
    const { client, calls } = clientWith(() => jsonResponse({ workout: {}, exercises: [] }));
    await client.getPlan();
    await client.getPlan(4);
    await client.getPlan(undefined, 'Upper body');
    expect(calls.map((c) => new URL(c.url).pathname + new URL(c.url).search)).toEqual([
      '/plan/next',
      '/workouts/4/plan',
      '/plan/next?rotation=Upper+body',
    ]);
  });

  it('history encodes the exercise name and optional limit', async () => {
    const { client, calls } = clientWith(() => jsonResponse([]));
    await client.getHistory('Bench Press', 5);
    await client.listLoggedExercises();
    const url = new URL(calls[0].url);
    expect(url.pathname).toBe('/history');
    expect(url.searchParams.get('exercise')).toBe('Bench Press');
    expect(url.searchParams.get('limit')).toBe('5');
    expect(new URL(calls[1].url).pathname).toBe('/history/exercises');
  });

  it('throws HissoApiError with the server message', async () => {
    const { client } = clientWith(() => jsonResponse({ error: 'That name is already used.' }, 409));
    await expect(client.saveWorkout({ name: 'X', exercises: [] })).rejects.toMatchObject({
      message: 'That name is already used.',
      status: 409,
    });
  });

  it('includes status, URL and body for non-JSON errors', async () => {
    const { client } = clientWith(() => new Response('error code: 1042', { status: 404 }));
    const error = await client.listWorkouts().catch((e: unknown) => e);
    expect(error).toBeInstanceOf(HissoApiError);
    expect((error as HissoApiError).message).toContain('Could not load workouts.');
    expect((error as HissoApiError).message).toContain('error code: 1042');
  });

  it('health is true on 200, false on error status or network failure', async () => {
    expect(await clientWith(() => jsonResponse({ ok: true })).client.health()).toBe(true);
    expect(await clientWith(() => jsonResponse({}, 401)).client.health()).toBe(false);
    expect(
      await clientWith(() => {
        throw new Error('down');
      }).client.health(),
    ).toBe(false);
  });
});
