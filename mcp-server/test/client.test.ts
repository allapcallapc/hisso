import { describe, expect, it, vi } from 'vitest';

import { HissoApiError, HissoClient } from '../src/client.js';

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

function clientWith(fetchImpl: typeof fetch, backendUrl = 'https://hisso-api.example.com'): HissoClient {
  return new HissoClient({ backendUrl, passphrase: 'letmein', fetchImpl });
}

describe('HissoClient', () => {
  it('sends the passphrase as a bearer token', async () => {
    const fetchImpl = vi.fn(async (_url: string | URL, init?: RequestInit) => {
      expect((init?.headers as Record<string, string>).Authorization).toBe('Bearer letmein');
      return jsonResponse([]);
    });
    await clientWith(fetchImpl as unknown as typeof fetch).listExercises();
    expect(fetchImpl).toHaveBeenCalledOnce();
  });

  it('strips a trailing slash from the backend URL', async () => {
    const fetchImpl = vi.fn(async (url: string | URL) => {
      expect(String(url)).toBe('https://hisso-api.example.com/exercises');
      return jsonResponse([]);
    });
    await clientWith(fetchImpl as unknown as typeof fetch, 'https://hisso-api.example.com/').listExercises();
  });

  it('listExercises parses the returned rows', async () => {
    const rows = [{ id: 1, name: 'Squat' }];
    const fetchImpl = vi.fn(async () => jsonResponse(rows));
    expect(await clientWith(fetchImpl as unknown as typeof fetch).listExercises()).toEqual(rows);
  });

  it('listExercises throws HissoApiError with the server message', async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({ error: 'Unauthorized' }, 401));
    await expect(clientWith(fetchImpl as unknown as typeof fetch).listExercises()).rejects.toMatchObject({
      message: 'Unauthorized',
      status: 401,
    });
  });

  it('addExercise POSTs the name and returns the created row', async () => {
    const fetchImpl = vi.fn(async (_url: string | URL, init?: RequestInit) => {
      expect(init?.method).toBe('POST');
      expect(JSON.parse(init?.body as string)).toEqual({ name: 'Deadlift' });
      return jsonResponse({ id: 2, name: 'Deadlift' }, 201);
    });
    expect(await clientWith(fetchImpl as unknown as typeof fetch).addExercise('Deadlift')).toEqual({
      id: 2,
      name: 'Deadlift',
    });
  });

  it('addExercise includes status, URL and body for non-JSON errors', async () => {
    const fetchImpl = vi.fn(async () => new Response('error code: 1042', { status: 404 }));
    const error = await clientWith(fetchImpl as unknown as typeof fetch)
      .addExercise('X')
      .catch((e: unknown) => e);
    expect(error).toBeInstanceOf(HissoApiError);
    expect((error as HissoApiError).status).toBe(404);
    expect((error as HissoApiError).message).toContain('Could not add the exercise.');
    expect((error as HissoApiError).message).toContain('error code: 1042');
  });

  it('health is true on 200, false on error status or network failure', async () => {
    expect(await clientWith((async () => jsonResponse({ ok: true })) as unknown as typeof fetch).health()).toBe(true);
    expect(await clientWith((async () => jsonResponse({}, 401)) as unknown as typeof fetch).health()).toBe(false);
    expect(
      await clientWith((async () => {
        throw new Error('down');
      }) as unknown as typeof fetch).health(),
    ).toBe(false);
  });
});
