import { describe, expect, it } from 'vitest';
import { baseEnvSchema, createService } from '../packages/core/src/index.ts';
import { remoteSessionCheck, SESSION_CHECK_TTL_MS, type AuthContext } from '../packages/auth-kit/src/index.ts';
import { clientError } from '../packages/contracts/src/index.ts';

const env = (extra: Record<string, string> = {}) => ({ ...baseEnvSchema.parse({ LOG_LEVEL: 'fatal', ...extra }), WORKER_ID: 1 });

describe('client address behind proxies', () => {
  it('ignores addresses a client wrote into X-Forwarded-For itself', async () => {
    const { app } = await createService({ name: 'ip-test', env: env() });
    app.get('/ip', async (request) => ({ ip: request.ip }));
    try {
      // The gateway (loopback) passes on what the web server appended last: the real client.
      const origin = await app.listen({ host: '127.0.0.1', port: 0 });
      const response = await fetch(`${origin}/ip`, { headers: { 'x-forwarded-for': '6.6.6.6, 203.0.113.9' } });
      expect(await response.json()).toEqual({ ip: '203.0.113.9' });
    } finally {
      await app.close();
    }
  });

  it('can still be told to believe every proxy', () => {
    expect(env({ TRUST_PROXY: 'true' }).TRUST_PROXY).toBe(true);
    expect(env({ TRUST_PROXY: 'false' }).TRUST_PROXY).toBe(false);
    expect(env().TRUST_PROXY).toBe('loopback, linklocal, uniquelocal');
  });
});

describe('session checks', () => {
  const auth: AuthContext = { userId: '11', deviceId: '22', sessionId: '33', role: 'user' };

  it('asks the auth service once per few seconds for an active session', async () => {
    let calls = 0;
    let clock = 1_000;
    const check = remoteSessionCheck(env(), async () => (calls++, true), () => clock);
    expect(await check(auth)).toBe(true);
    expect(await check(auth)).toBe(true);
    expect(calls).toBe(1);
    clock += SESSION_CHECK_TTL_MS + 1;
    expect(await check(auth)).toBe(true);
    expect(calls).toBe(2);
  });

  it('never keeps a signed-out answer', async () => {
    let calls = 0;
    const check = remoteSessionCheck(env(), async () => (calls++, false));
    expect(await check(auth)).toBe(false);
    expect(await check(auth)).toBe(false);
    expect(calls).toBe(2);
  });

  it('reports the auth service being down instead of letting the caller in', async () => {
    const check = remoteSessionCheck(env(), async () => { throw new Error('down'); });
    await expect(check(auth)).rejects.toMatchObject({ code: 'unavailable' });
  });
});

describe('client error reports', () => {
  it('accepts a short report and refuses an empty one', () => {
    expect(clientError.parse({ platform: 'web', message: 'boom' })).toMatchObject({ version: '', stack: '', path: '' });
    expect(() => clientError.parse({ platform: 'web', message: '' })).toThrow();
    expect(() => clientError.parse({ platform: 'desktop', message: 'x' })).toThrow();
  });
});
