import type { FastifyRequest } from 'fastify';
import { expect, it } from 'vitest';
import { baseEnvSchema, createService } from '../packages/core/src/index.ts';
import type { Context } from '../services/chat/src/context.ts';
import { registerMessageRoutes } from '../services/chat/src/messages.ts';

it('pins and unpins batches, keeps their chosen duration, and enforces capacity and membership', async () => {
  const { app } = await createService({
    name: 'chat',
    env: { ...baseEnvSchema.parse({ LOG_LEVEL: 'fatal' }), WORKER_ID: 1 },
  });
  const available = Array.from({ length: 13 }, (_, i) => String(100 + i));
  const pins = new Map<string, Date | null>([['112', new Date(0)]]);
  let events = 0;
  let locks = 0;
  let eventId = 400;
  const db = {
    async one(sql: string, params: string[]) {
      if (sql === 'SELECT id FROM conversations WHERE id = ? FOR UPDATE') {
        locks++;
        return { id: params[0] };
      }
      if (sql.includes('FROM conversation_members cm')) return params[0] === '10' ? {
        conversation_id: '10', kind: 'group', user_id: params[1],
        role: params[1] === '11' ? 'admin' : 'member', joined_at: new Date(0),
        left_at: null, cleared_before_message_id: '0',
      } : null;
      if (sql.includes('edit_info_policy')) return { edit_info_policy: 'admins' };
      throw new Error('Unexpected SQL: ' + sql);
    },
    async query(sql: string, params: Array<Date | string>) {
      if (sql.startsWith('SELECT m.id FROM messages')) {
        return params.slice(1, -3).filter((id) => available.includes(String(id))).map((id) => ({ id }));
      }
      if (sql.startsWith('SELECT message_id FROM conversation_pins')) return [...pins.keys()].map((message_id) => ({ message_id }));
      if (sql.startsWith('SELECT user_id FROM conversation_members')) return [{ user_id: '11' }, { user_id: '12' }];
      throw new Error('Unexpected SQL: ' + sql);
    },
    async run(sql: string, params: Array<string | Date | null>) {
      if (sql.startsWith('DELETE p FROM conversation_pins')) {
        for (const [id, expiresAt] of pins) if (expiresAt && expiresAt.getTime() <= Date.now()) pins.delete(id);
      } else if (sql.startsWith('INSERT INTO conversation_pins')) {
        for (let i = 0; i < params.length; i += 4) pins.set(String(params[i + 1]), params[i + 3] as Date | null);
      } else if (sql.startsWith('DELETE FROM conversation_pins')) {
        for (const id of params.slice(1)) pins.delete(String(id));
      } else if (sql.startsWith('INSERT INTO outbox')) {
        events++;
      } else throw new Error('Unexpected SQL: ' + sql);
      return { affectedRows: 1 };
    },
    tx: async (callback: (tx: unknown) => Promise<unknown>) => callback(db),
  };
  registerMessageRoutes(app, {
    db, ids: { next: () => String(++eventId) }, relay: { kick() {} },
    guards: { requireAuth: async (request: FastifyRequest) => {
      request.auth = { userId: String(request.headers['x-test-user'] ?? '11'), deviceId: '21', sessionId: '31', role: 'user' };
    } },
  } as unknown as Context);
  try {
    const origin = await app.listen({ host: '127.0.0.1', port: 0 });
    const change = (messageIds: string[], pinned: boolean, seconds: number | null, user = '11') => fetch(origin + '/chat/conversations/10/pins', {
      method: 'PUT', headers: { 'content-type': 'application/json', 'x-test-user': user },
      body: JSON.stringify({ messageIds, pinned, seconds }),
    });
    expect((await change(['100', '101'], true, 86_400, '12')).status).toBe(403);
    expect((await change(['100', '199'], true, 86_400)).status).toBe(404);
    expect(events).toBe(0);
    expect((await change(available.slice(0, 9), true, 86_400)).status).toBe(200);
    expect(pins.size).toBe(9);
    expect(pins.has('112')).toBe(false);
    expect(pins.get('100')!.getTime() - Date.now()).toBeGreaterThan(86_390_000);

    const overflow = await change(['109', '110'], true, 604_800);
    expect(overflow.status).toBe(409);
    expect(await overflow.json()).toMatchObject({ error: { details: { reason: 'pin_limit' } } });
    expect(pins.size).toBe(9);
    expect(pins.has('109')).toBe(false);

    expect((await change(['100', '101'], false, null)).status).toBe(200);
    expect((await change(['109', '110'], true, null)).status).toBe(200);
    expect(pins.get('109')).toBeNull();
    expect(pins.get('110')).toBeNull();
    expect(events).toBe(3);
    expect(locks).toBe(6);
  } finally {
    await app.close();
  }
});
