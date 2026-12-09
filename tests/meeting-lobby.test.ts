import type { FastifyRequest } from 'fastify';
import { describe, expect, it, vi } from 'vitest';
import { baseEnvSchema, createService } from '../packages/core/src/index.ts';
import type { Context } from '../services/meet/src/context.ts';
import { registerMeetingRoutes } from '../services/meet/src/meetings.ts';

const url = '/meet/meetings/abc-defg-hij/lobby';

async function lobby({
  access = 'open',
  hasSession = true,
  invited = false,
  locked = false,
  admission = 'admitted',
} = {}) {
  const { app } = await createService({
    name: 'meet',
    env: { ...baseEnvSchema.parse({ LOG_LEVEL: 'fatal' }), WORKER_ID: 1 },
  });
  const connectedUsers = vi.fn(async (room: string) =>
    new Set(room === 'meet-20' ? ['11', '12', '13', '14', 'recorder'] : ['16']));
  const ctx = {
    guards: {
      requireAuth: async (request: FastifyRequest) => {
        request.auth = { userId: '11', deviceId: '22', sessionId: '33', role: 'user' };
      },
    },
    lk: { connectedUsers },
    db: {
      one: async (sql: string) => {
        if (sql.includes('FROM meetings')) return { id: '10', code: 'abc-defg-hij', host_id: '12', access, status: 'live' };
        if (sql.includes('FROM meeting_sessions')) return hasSession ? { id: '20', room_name: 'meet-20' } : null;
        if (sql.includes('FROM meeting_cohosts')) return null;
        if (sql.includes('FROM meeting_invitees')) return invited ? { invited: 1 } : null;
        if (sql.includes('FROM meeting_controls')) return { locked: Number(locked) };
        throw new Error(`Unexpected query: ${sql}`);
      },
      query: async (sql: string) => {
        if (sql.includes('FROM breakout_rooms')) return [{ room_name: 'meet-20-b21' }];
        if (sql.includes('FROM meeting_participants')) return [
          { user_id: '11', admission },
          { user_id: '12', admission: 'admitted' },
          { user_id: '13', admission: 'admitted' },
          { user_id: '14', admission: 'waiting' },
          { user_id: '15', admission: 'admitted' },
          { user_id: '16', admission: 'admitted' },
        ];
        throw new Error(`Unexpected query: ${sql}`);
      },
    },
  } as unknown as Context;
  registerMeetingRoutes(app, ctx);
  const origin = await app.listen({ host: '127.0.0.1', port: 0 });
  return { app, connectedUsers, read: () => fetch(origin + url) };
}

describe('meeting lobby presence', () => {
  it('counts connected, admitted guests and returns only the first two other people', async () => {
    const { app, connectedUsers, read } = await lobby();
    try {
      const [first, second] = await Promise.all([read(), read()]);
      expect(first.status).toBe(200);
      expect(first.headers.get('cache-control')).toBe('private, no-store');
      const presence = await first.json();
      expect(presence).toEqual({ participantCount: 3, participantIds: ['12', '13'] });
      expect(await second.json()).toEqual(presence);
      expect(connectedUsers).toHaveBeenCalledTimes(2);
    } finally {
      await app.close();
    }
  });

  it.each([{ access: 'restricted' }, { access: 'trusted' }, { locked: true }, { admission: 'removed' }])(
    'keeps names private for a viewer without lobby access (%j)', async (rules) => {
      const { app, read } = await lobby(rules);
      try {
        expect(await (await read()).json()).toEqual({ participantCount: 3, participantIds: [] });
      } finally {
        await app.close();
      }
    },
  );

  it('shows names to invitees in an invitation-only meeting', async () => {
    const { app, read } = await lobby({ access: 'restricted', invited: true });
    try {
      expect(await (await read()).json()).toEqual({ participantCount: 3, participantIds: ['12', '13'] });
    } finally {
      await app.close();
    }
  });

  it('returns an empty lobby without querying LiveKit when no session exists', async () => {
    const { app, connectedUsers, read } = await lobby({ hasSession: false });
    try {
      expect(await (await read()).json()).toEqual({ participantCount: 0, participantIds: [] });
      expect(connectedUsers).not.toHaveBeenCalled();
    } finally {
      await app.close();
    }
  });

  it('reports an unavailable media server and retries on the next read', async () => {
    const { app, connectedUsers, read } = await lobby();
    connectedUsers.mockRejectedValueOnce(new Error('Media server offline'));
    try {
      expect((await read()).status).toBe(503);
      expect(await (await read()).json()).toEqual({ participantCount: 3, participantIds: ['12', '13'] });
    } finally {
      await app.close();
    }
  });
});
