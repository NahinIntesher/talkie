import type { FastifyRequest } from 'fastify';
import { expect, it } from 'vitest';
import { baseEnvSchema, createService } from '../packages/core/src/index.ts';
import type { Context } from '../services/meet/src/context.ts';
import { registerMeetingRoutes } from '../services/meet/src/meetings.ts';

it('returns the signed-in viewer’s last joined meeting even when it is outside their normal list', async () => {
  const { app } = await createService({
    name: 'meet',
    env: { ...baseEnvSchema.parse({ LOG_LEVEL: 'fatal' }), WORKER_ID: 1 },
  });
  const meeting = (id: string, code: string, hostId: string, status: string) => ({
    id, code, host_id: hostId, status, title: code, description: '',
    scheduled_start_at: null, scheduled_end_at: null, access: 'open',
    created_at: new Date('2026-12-09T09:00:00Z'),
  });
  const hosted = meeting('101', 'aaa-bbbb-ccc', '11', 'scheduled');
  const linkOnly = meeting('102', 'ddd-eeee-fff', '19', 'ended');
  const lastJoined = new Map([['11', linkOnly], ['12', hosted]]);
  registerMeetingRoutes(app, {
    guards: { requireAuth: async (request: FastifyRequest) => {
      request.auth = { userId: String(request.headers['x-test-user']), deviceId: '21', sessionId: '31', role: 'user' };
    } },
    db: {
      async one(sql: string, parameters: string[]) {
        if (sql.includes('FROM meeting_participants p')) {
          expect(sql).toContain("p.last_joined_at IS NOT NULL AND m.status <> 'cancelled'");
          expect(sql).toContain('i.user_id = p.user_id AND i.hidden_at IS NOT NULL');
          expect(sql).toContain('ORDER BY p.last_joined_at DESC, p.id DESC LIMIT 1');
          expect(parameters).toHaveLength(1);
          return lastJoined.get(parameters[0]!) ?? null;
        }
        if (sql.includes('FROM meeting_controls')) return {};
        if (sql.includes('FROM meeting_sessions') || sql.includes('FROM meeting_cohosts')) return null;
        throw new Error('Unexpected query: ' + sql);
      },
      async query(sql: string, parameters: string[]) {
        if (sql.includes('AS invitation_pending')) return parameters[0] === '11' ? [{ ...hosted, invitation_pending: 0 }] : [];
        if (sql.includes('FROM meeting_cohosts') || sql.includes('FROM meeting_invitees')) return [];
        throw new Error('Unexpected query: ' + sql);
      },
    },
  } as unknown as Context);
  try {
    const origin = await app.listen({ host: '127.0.0.1', port: 0 });
    const list = async (userId: string) => {
      const response = await fetch(origin + '/meet/meetings', { headers: { 'x-test-user': userId } });
      expect(response.status).toBe(200);
      return response.json();
    };
    expect(await list('11')).toMatchObject({
      meetings: [{ id: '101' }], invitations: [], recentMeeting: { id: '102', status: 'ended' },
    });
    expect(await list('12')).toMatchObject({ meetings: [], recentMeeting: { id: '101' } });
    expect(await list('13')).toMatchObject({ meetings: [], recentMeeting: null });
  } finally {
    await app.close();
  }
});
