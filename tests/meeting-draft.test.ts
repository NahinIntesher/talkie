import type { FastifyRequest } from 'fastify';
import { expect, it, vi } from 'vitest';
import { baseEnvSchema, createService } from '../packages/core/src/index.ts';
import type { Context } from '../services/meet/src/context.ts';
import { registerMeetingRoutes } from '../services/meet/src/meetings.ts';

it('creates the previewed link once with the selected access and invitees', async () => {
  const { app } = await createService({
    name: 'meet',
    env: { ...baseEnvSchema.parse({ LOG_LEVEL: 'fatal' }), WORKER_ID: 1 },
  });
  let id = 100;
  let meeting: Record<string, unknown> | null = null;
  const invitees: string[] = [];
  const run = vi.fn(async (sql: string, values: string[]) => {
    if (sql.includes('INSERT INTO meetings')) {
      if (meeting) throw Object.assign(new Error('Duplicate meeting'), { code: 'ER_DUP_ENTRY' });
      const [meetingId, code, title, description, hostId, , , access] = values;
      meeting = { id: meetingId, code, title, description, host_id: hostId, access, status: 'scheduled', created_at: new Date() };
    }
    if (sql.includes('INSERT INTO meeting_invitees')) invitees.push(values[1]!);
  });
  const ctx = {
    env: { INTERNAL_TOKEN: 'test-meeting-draft-signing-key' },
    ids: { next: () => String(++id) },
    relay: { kick: vi.fn() },
    guards: { requireAuth: async (request: FastifyRequest) => {
      const userId = request.headers['x-test-user'] === '12' ? '12' : '11';
      request.auth = { userId, deviceId: '22', sessionId: '33', role: 'user' };
    } },
    db: {
      tx: async (callback: (transaction: { run: typeof run }) => Promise<void>) => callback({ run }),
      one: async (sql: string) => sql.includes('FROM meetings') ? meeting : sql.includes('FROM meeting_controls') ? {} : null,
      query: async (sql: string) => sql.includes('FROM meeting_invitees') ? invitees.map((user_id) => ({ user_id })) : [],
    },
  } as unknown as Context;
  registerMeetingRoutes(app, ctx);
  try {
    const origin = await app.listen({ host: '127.0.0.1', port: 0 });
    const prepared = await fetch(origin + '/meet/meetings/draft', { method: 'POST' });
    expect(prepared.status).toBe(200);
    expect(run).not.toHaveBeenCalled();
    const { code, token } = await prepared.json() as { code: string; token: string };
    const payload = { draftToken: token, access: 'restricted', inviteeIds: ['12'] };
    const create = (user = '11') => fetch(origin + '/meet/meetings', { method: 'POST',
      headers: { 'content-type': 'application/json', 'x-test-user': user }, body: JSON.stringify(payload) });
    const created = await create();
    expect(created.status).toBe(201);
    const { meeting: saved } = await created.json() as { meeting: { id: string } };
    expect(saved).toMatchObject({ code, access: 'restricted', inviteeIds: ['12'] });

    const retried = await create();
    const { meeting: retriedMeeting } = await retried.json() as { meeting: { id: string } };
    expect(retriedMeeting.id).toBe(saved.id);
    expect(invitees).toEqual(['12']);
    const outbox = run.mock.calls.filter(([sql]) => sql.includes('INSERT INTO outbox'));
    expect(outbox).toHaveLength(1);

    const anotherAccount = await create('12');
    expect(anotherAccount.status).toBe(409);
  } finally {
    await app.close();
  }
});
