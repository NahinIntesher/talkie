import { afterEach, expect, it, vi } from 'vitest';
import type { SessionTokens } from '@talkie/contracts';
import { api, tokenStore } from '../apps/web/lib/api.ts';

afterEach(() => {
  vi.unstubAllGlobals();
  tokenStore.set(null);
  tokenStore.onSignedOut(null);
});

it.each([503, 401])('handles a %i refresh response without confusing outages and revoked sessions', async (status) => {
  const signedOut = vi.fn();
  tokenStore.set({ accessToken: 'test-access-token' } as SessionTokens);
  tokenStore.onSignedOut(signedOut);
  vi.stubGlobal('fetch', async (route: string) => {
    if (route === '/api/auth/refresh' && status === 503) return new Response('Temporarily offline', { status });
    return Response.json({ error: { code: 'unauthorized', message: 'Expired' } }, { status: 401 });
  });
  await expect(api('/users/me')).rejects.toMatchObject({ status });
  expect(signedOut).toHaveBeenCalledTimes(status === 401 ? 1 : 0);
  expect(tokenStore.get()).toBe(status === 401 ? null : 'test-access-token');
});
