import type { FastifyRequest } from 'fastify';
import type { WireMessage } from '@talkie/contracts';
import { expect, it, vi } from 'vitest';
import { baseEnvSchema, createService } from '../packages/core/src/index.ts';
import type { Context, MessageRow } from '../services/chat/src/context.ts';
import { registerMessageRoutes } from '../services/chat/src/messages.ts';

it('removes a message privately, publishes public deletion once and lets recipients hide the notice', async () => {
  const { app } = await createService({
    name: 'chat',
    env: { ...baseEnvSchema.parse({ LOG_LEVEL: 'fatal' }), WORKER_ID: 1 },
  });
  const message: MessageRow = {
    id: '100', conversation_id: '10', sender_id: '11', sender_device_id: '21', kind: 'text',
    ciphertext: Buffer.from('encrypted'), nonce: Buffer.alloc(24), sealed_key: null, wrap_device_id: null,
    system_event: null, reply_to_id: null, forwarded_count: 0, edited_at: null, deleted_at: null,
    expires_at: null, created_at: new Date(),
  };
  const hidden = new Set<string>();
  const events: Array<{ change: string; recipients: string[]; deletedAt?: string }> = [];
  let eventId = 400;
  const db = {
    async one(sql: string, params: string[]) {
      if (sql.includes('FROM messages m')) return { ...message };
      if (sql.includes('FROM conversation_members cm')) return {
        conversation_id: '10', kind: 'direct', user_id: params[1], role: 'member', joined_at: new Date(0),
        left_at: null, cleared_before_message_id: '0',
      };
      if (sql.includes('FROM message_hidden')) return hidden.has(params[0]!) ? { found: 1 } : null;
      throw new Error(`Unexpected query: ${sql}`);
    },
    async query(sql: string) {
      return sql.startsWith('SELECT user_id FROM conversation_members') ? [{ user_id: '11' }, { user_id: '12' }] : [];
    },
    async run(sql: string, params: Array<Date | string>) {
      if (sql.startsWith('INSERT IGNORE INTO message_hidden')) {
        const key = String(params[0]);
        if (hidden.has(key)) return { affectedRows: 0 };
        hidden.add(key);
      } else if (sql.startsWith('UPDATE messages')) {
        if (message.deleted_at) return { affectedRows: 0 };
        message.ciphertext = message.nonce = null;
        message.deleted_at = params[0] as Date;
      } else if (sql.startsWith('INSERT INTO outbox')) {
        events.push(JSON.parse(String(params[3])));
      }
      return { affectedRows: 1 };
    },
    tx: async (callback: (tx: unknown) => Promise<unknown>) => callback(db),
  };
  const ctx = {
    db, ids: { next: () => String(++eventId) }, relay: { kick: vi.fn() }, media: { release: vi.fn() },
    guards: { requireAuth: async (request: FastifyRequest) => {
      const userId = request.headers['x-test-user'] === '12' ? '12' : '11';
      request.auth = { userId, deviceId: '21', sessionId: '31', role: 'user' };
    } },
  } as unknown as Context;
  registerMessageRoutes(app, ctx);
  try {
    const origin = await app.listen({ host: '127.0.0.1', port: 0 });
    const url = origin + '/chat/messages/100';
    const get = (userId: string) => fetch(url, { headers: { 'x-test-user': userId } });
    const remove = (userId: string, scope: string) => fetch(`${url}?scope=${scope}`, {
      method: 'DELETE', headers: { 'x-test-user': userId },
    });
    expect((await get('12')).status).toBe(200);
    expect((await remove('12', 'everyone')).status).toBe(403);
    expect((await remove('11', 'me')).status).toBe(200);
    expect((await get('11')).status).toBe(404);
    const otherMessage = async () => (await (await get('12')).json() as { message: WireMessage }).message;
    expect((await otherMessage()).ciphertext).toBeTruthy();

    const result = await (await remove('11', 'everyone')).json() as { deletedAt: string };
    expect(result.deletedAt).toEqual(expect.any(String));
    expect(await otherMessage()).toMatchObject({ ciphertext: null, deletedAt: result.deletedAt });
    expect(await (await remove('11', 'everyone')).json()).toMatchObject({ deletedAt: result.deletedAt });
    expect((await remove('12', 'me')).status).toBe(200);
    expect((await get('12')).status).toBe(404);
    expect(events.map(({ change, recipients }) => [change, recipients])).toEqual([
      ['hide', ['11']], ['delete', ['11', '12']], ['hide', ['12']],
    ]);
  } finally {
    await app.close();
  }
});
