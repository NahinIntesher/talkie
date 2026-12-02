import type { FastifyInstance } from 'fastify';
import { z } from 'zod';
import { fail } from '@talkie/core';
import { caller } from '@talkie/auth-kit';
import * as contract from '@talkie/contracts';
import { decode, emit, type Context } from './context.ts';

interface StatusRow {
  id: string;
  owner_id: string;
  sender_device_id: string;
  kind: contract.WireStatus['kind'];
  ciphertext: Buffer;
  nonce: Buffer;
  sealed_key: Buffer | null;
  created_at: Date;
  expires_at: Date;
  viewed: number;
  my_reaction?: string | null;
}

const toWire = (row: StatusRow): contract.WireStatus => ({
  id: row.id,
  ownerId: row.owner_id,
  senderDeviceId: row.sender_device_id,
  kind: row.kind,
  ciphertext: row.ciphertext.toString('base64url'),
  nonce: row.nonce.toString('base64url'),
  sealedKey: row.sealed_key ? row.sealed_key.toString('base64url') : null,
  createdAt: row.created_at.toISOString(),
  expiresAt: row.expires_at.toISOString(),
  viewed: Number(row.viewed) === 1,
});

/**
 * Status updates: shared for 24 hours with an audience the owner's device chooses (contacts, all except…,
 * only share with…). End-to-end encrypted exactly like messages.
 */
export function registerStatusRoutes(app: FastifyInstance, ctx: Context) {
  const { db, guards } = ctx;
  const auth = { preHandler: guards.requireAuth };

  /** Device keys of the people a status will be shared with. */
  app.post('/chat/status/devices', auth, async (request) => {
    const { userIds } = z.object({ userIds: z.array(contract.id).max(5000) }).parse(request.body);
    const me = caller(request);
    return { devices: await ctx.devices.forUsers([...new Set([...userIds, me.userId])], true) };
  });

  app.post('/chat/status', { ...auth, bodyLimit: 4 * 1024 * 1024, config: { rateLimit: { max: 30, timeWindow: '1 minute' } } }, async (request, reply) => {
    const me = caller(request);
    const input = contract.createStatus.parse(request.body);
    if (input.kind !== 'text' && !input.mediaId) fail('bad_request', 'Attach the photo or video.');
    if (input.mediaId && !(await ctx.media.verify(me.userId, [input.mediaId], ['status'])).length) fail('bad_request', 'The file is still uploading.');
    const audience = [...new Set(input.audience)].filter((id) => id !== me.userId);
    const relationships = audience.length ? await ctx.users.relationships(me.userId, audience) : [];
    const allowed = audience.filter((id) => relationships.find((r) => r.userId === id && !r.blocked));
    const devices = await ctx.devices.forUsers([...allowed, me.userId], true);
    const valid = new Set(devices.map((d) => d.deviceId));
    valid.add(me.deviceId);
    const keys = input.keys.filter((key) => valid.has(key.deviceId));
    const keyed = new Set(keys.map((key) => key.deviceId));
    if (devices.some((device) => !keyed.has(device.deviceId))) {
      return reply.status(409).send({ error: { code: 'devices_changed', message: 'Status recipients changed. Try posting again.' } });
    }
    const reachable = new Set(devices.map((device) => device.userId));
    const recipients = allowed.filter((id) => reachable.has(id));
    const id = ctx.ids.next();
    await db.tx(async (tx) => {
      await tx.run('INSERT INTO statuses (id, owner_id, sender_device_id, kind, ciphertext, nonce, media_id, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', [
        id,
        me.userId,
        me.deviceId,
        input.kind,
        decode(input.ciphertext),
        decode(input.nonce),
        input.mediaId ?? null,
        new Date(Date.now() + contract.STATUS_TTL_MS),
      ]);
      for (let offset = 0; offset < recipients.length; offset += 500) {
        const batch = recipients.slice(offset, offset + 500);
        await tx.run(`INSERT INTO status_audience (status_id, user_id) VALUES ${batch.map(() => '(?, ?)').join(',')}`, batch.flatMap((user) => [id, user]));
      }
      for (let offset = 0; offset < keys.length; offset += 500) {
        const batch = keys.slice(offset, offset + 500);
        await tx.run(`INSERT INTO status_keys (status_id, device_id, sealed_key) VALUES ${batch.map(() => '(?, ?, ?)').join(',')}`, batch.flatMap((key) => [id, key.deviceId, decode(key.sealedKey)]));
      }
      await emit(tx, ctx, 'status.updated', id, [me.userId, ...recipients], { statusId: id, ownerId: me.userId, change: 'posted' });
    });
    ctx.relay.kick();
    reply.status(201);
    return { id, sharedWith: recipients.length };
  });

  /** My own updates and everyone else's that I may see, newest first, grouped on the client by owner. */
  app.get('/chat/status/feed', auth, async (request) => {
    const me = caller(request);
    const columns = `s.id, s.owner_id, s.sender_device_id, s.kind, s.ciphertext, s.nonce, k.sealed_key, s.created_at, s.expires_at,
      EXISTS(SELECT 1 FROM status_views v WHERE v.status_id = s.id AND v.viewer_id = ?) AS viewed,
      (SELECT v.reaction FROM status_views v WHERE v.status_id = s.id AND v.viewer_id = ?) AS my_reaction`;
    const [mine, others, muted] = await Promise.all([
      db.query<StatusRow>(
        `SELECT ${columns} FROM statuses s LEFT JOIN status_keys k ON k.status_id = s.id AND k.device_id = ?
         WHERE s.owner_id = ? AND s.expires_at > CURRENT_TIMESTAMP(3) ORDER BY s.id`,
        [me.userId, me.userId, me.deviceId, me.userId],
      ),
      db.query<StatusRow>(
        `SELECT ${columns} FROM status_audience a JOIN statuses s ON s.id = a.status_id
         LEFT JOIN status_keys k ON k.status_id = s.id AND k.device_id = ?
         WHERE a.user_id = ? AND s.expires_at > CURRENT_TIMESTAMP(3) ORDER BY s.id LIMIT 2000`,
        [me.userId, me.userId, me.deviceId, me.userId],
      ),
      db.query<{ muted_id: string }>('SELECT muted_id FROM status_mutes WHERE user_id = ?', [me.userId]),
    ]);
    const viewCounts = mine.length
      ? await db.query<{ status_id: string; total: number; reactions: number }>(
          `SELECT status_id, COUNT(*) AS total, SUM(reaction IS NOT NULL) AS reactions FROM status_views WHERE status_id IN (${mine.map(() => '?').join(',')}) GROUP BY status_id`,
          mine.map((s) => s.id),
        )
      : [];
    const counts = new Map(viewCounts.map((row) => [row.status_id, Number(row.total)]));
    const reactions = new Map(viewCounts.map((row) => [row.status_id, Number(row.reactions ?? 0)]));
    const owners = [...new Set(others.map((row) => row.owner_id))];
    const relationships = await ctx.users.relationships(me.userId, owners);
    const visible = new Set(relationships.filter((relation) => !relation.blocked).map((relation) => relation.userId));
    return {
      mine: mine.map((row) => ({ ...toWire(row), viewCount: counts.get(row.id) ?? 0, reactionCount: reactions.get(row.id) ?? 0 })),
      others: others.filter((row) => visible.has(row.owner_id)).map((row) => ({ ...toWire(row), myReaction: row.my_reaction ?? null })),
      mutedOwnerIds: muted.map((row) => row.muted_id),
    };
  });

  /**
   * A device that joined after a status was posted (a new phone, a PIN restore) has no key for it.
   * It asks here; the owners' posting devices hear about it and seal the same key for it (see /reshare).
   */
  app.post('/chat/status/request-keys', { ...auth, config: { rateLimit: { max: 20, timeWindow: '1 minute' } } }, async (request) => {
    const me = caller(request);
    const rows = await db.query<{ id: string; owner_id: string }>(
      `SELECT s.id, s.owner_id FROM statuses s
       LEFT JOIN status_keys k ON k.status_id = s.id AND k.device_id = ?
       WHERE k.status_id IS NULL AND s.expires_at > CURRENT_TIMESTAMP(3)
         AND (s.owner_id = ? OR EXISTS (SELECT 1 FROM status_audience a WHERE a.status_id = s.id AND a.user_id = ?))
       LIMIT 500`,
      [me.deviceId, me.userId, me.userId],
    );
    const owners = [...new Set(rows.map((row) => row.owner_id))];
    if (!owners.length) return { owners: 0 };
    await db.tx(async (tx) => {
      for (const owner of owners) await emit(tx, ctx, 'status.updated', `${owner}:${me.deviceId}`, [owner], { ownerId: owner, change: 'keys_wanted' });
    });
    ctx.relay.kick();
    return { owners: owners.length };
  });

  /** For the device that posted them: my live statuses and the devices (mine and my audience's) still without a key. */
  app.get('/chat/status/reshare', auth, async (request) => {
    const me = caller(request);
    const statuses = await db.query<{ id: string; sealed_key: Buffer | null }>(
      `SELECT s.id, k.sealed_key FROM statuses s LEFT JOIN status_keys k ON k.status_id = s.id AND k.device_id = ?
       WHERE s.owner_id = ? AND s.sender_device_id = ? AND s.expires_at > CURRENT_TIMESTAMP(3)`,
      [me.deviceId, me.userId, me.deviceId],
    );
    const usable = statuses.filter((s) => s.sealed_key);
    if (!usable.length) return { items: [] };
    const ids = usable.map((s) => s.id);
    const [audience, keyed] = await Promise.all([
      db.query<{ status_id: string; user_id: string }>(`SELECT status_id, user_id FROM status_audience WHERE status_id IN (${ids.map(() => '?').join(',')})`, ids),
      db.query<{ status_id: string; device_id: string }>(`SELECT status_id, device_id FROM status_keys WHERE status_id IN (${ids.map(() => '?').join(',')})`, ids),
    ]);
    const users = [...new Set([me.userId, ...audience.map((a) => a.user_id)])];
    const relationships = await ctx.users.relationships(me.userId, users.filter((id) => id !== me.userId));
    const allowed = new Set([me.userId, ...relationships.filter((r) => !r.blocked).map((r) => r.userId)]);
    const devices = await ctx.devices.forUsers([...allowed], true);
    const has = new Set(keyed.map((k) => `${k.status_id}:${k.device_id}`));
    const items = usable
      .map((status) => {
        const people = new Set([me.userId, ...audience.filter((a) => a.status_id === status.id).map((a) => a.user_id)]);
        const missing = devices.filter((d) => people.has(d.userId) && !has.has(`${status.id}:${d.deviceId}`));
        return { id: status.id, sealedKey: status.sealed_key!.toString('base64url'), missing: missing.map((d) => ({ deviceId: d.deviceId, identityKey: d.identityKey })) };
      })
      .filter((item) => item.missing.length);
    return { items };
  });

  app.post('/chat/status/reshare', { ...auth, bodyLimit: 2 * 1024 * 1024 }, async (request) => {
    const me = caller(request);
    const { items } = z
      .object({ items: z.array(z.object({ id: contract.id, keys: z.array(z.object({ deviceId: contract.id, sealedKey: z.string().min(1).max(512) })).max(2000) })).max(200) })
      .parse(request.body);
    if (!items.length) return { added: 0 };
    const ids = items.map((item) => item.id);
    const owned = await db.query<{ id: string }>(
      `SELECT id FROM statuses WHERE id IN (${ids.map(() => '?').join(',')}) AND owner_id = ? AND sender_device_id = ? AND expires_at > CURRENT_TIMESTAMP(3)`,
      [...ids, me.userId, me.deviceId],
    );
    const ok = new Set(owned.map((row) => row.id));
    const audience = ok.size
      ? await db.query<{ status_id: string; user_id: string }>(`SELECT status_id, user_id FROM status_audience WHERE status_id IN (${[...ok].map(() => '?').join(',')})`, [...ok])
      : [];
    const devices = await ctx.devices.forUsers([...new Set([me.userId, ...audience.map((a) => a.user_id)])], true);
    const ownerOf = new Map(devices.map((d) => [d.deviceId, d.userId]));
    const rows: Array<[string, string, Buffer]> = [];
    const told = new Set<string>();
    for (const item of items) {
      if (!ok.has(item.id)) continue;
      const people = new Set([me.userId, ...audience.filter((a) => a.status_id === item.id).map((a) => a.user_id)]);
      for (const key of item.keys) {
        const user = ownerOf.get(key.deviceId);
        if (!user || !people.has(user)) continue;
        rows.push([item.id, key.deviceId, decode(key.sealedKey)]);
        told.add(user);
      }
    }
    if (!rows.length) return { added: 0 };
    await db.tx(async (tx) => {
      for (let offset = 0; offset < rows.length; offset += 500) {
        const batch = rows.slice(offset, offset + 500);
        await tx.run(`INSERT IGNORE INTO status_keys (status_id, device_id, sealed_key) VALUES ${batch.map(() => '(?, ?, ?)').join(',')}`, batch.flat());
      }
      await emit(tx, ctx, 'status.updated', `${me.userId}:keys:${Date.now()}`, [...told], { ownerId: me.userId, change: 'keys' });
    });
    ctx.relay.kick();
    return { added: rows.length };
  });

  app.post('/chat/status/:id/view', auth, async (request) => {
    const me = caller(request);
    const { id } = z.object({ id: contract.id }).parse(request.params);
    const { reaction } = z.object({ reaction: z.string().min(1).max(16).nullable().default(null) }).parse(request.body ?? {});
    const status = await db.one<{ owner_id: string }>(
      'SELECT s.owner_id FROM statuses s JOIN status_audience a ON a.status_id = s.id AND a.user_id = ? WHERE s.id = ? AND s.expires_at > CURRENT_TIMESTAMP(3)',
      [me.userId, id],
    );
    if (!status) return fail('not_found', 'This status is no longer available.');
    const [relationship] = await ctx.users.relationships(me.userId, [status.owner_id]);
    if (!relationship || relationship.blocked) fail('not_found', 'This status is no longer available.');
    await db.tx(async (tx) => {
      const result = await tx.run(
        `INSERT INTO status_views (status_id, viewer_id, reaction) VALUES (?, ?, ?)
         ON DUPLICATE KEY UPDATE reaction = COALESCE(VALUES(reaction), reaction)`,
        [id, me.userId, reaction],
      );
      if (result.affectedRows) await emit(tx, ctx, 'status.updated', id, [status!.owner_id], { statusId: id, ownerId: status!.owner_id, change: 'view', by: me.userId });
    });
    ctx.relay.kick();
    return { ok: true };
  });

  app.get('/chat/status/:id/viewers', auth, async (request) => {
    const me = caller(request);
    const { id } = z.object({ id: contract.id }).parse(request.params);
    const status = await db.one<{ owner_id: string }>('SELECT owner_id FROM statuses WHERE id = ?', [id]);
    if (!status || status.owner_id !== me.userId) fail('not_found', 'Status not found.');
    const rows = await db.query<{ viewer_id: string; viewed_at: Date; reaction: string | null }>(
      'SELECT viewer_id, viewed_at, reaction FROM status_views WHERE status_id = ? ORDER BY viewed_at DESC',
      [id],
    );
    const viewers: contract.StatusViewer[] = rows.map((row) => ({ userId: row.viewer_id, viewedAt: row.viewed_at.toISOString(), reaction: row.reaction }));
    return { viewers };
  });

  app.delete('/chat/status/:id', auth, async (request) => {
    const me = caller(request);
    const { id } = z.object({ id: contract.id }).parse(request.params);
    const status = await db.one<{ owner_id: string; media_id: string | null }>('SELECT owner_id, media_id FROM statuses WHERE id = ?', [id]);
    if (!status || status.owner_id !== me.userId) fail('not_found', 'Status not found.');
    const audience = (await db.query<{ user_id: string }>('SELECT user_id FROM status_audience WHERE status_id = ?', [id])).map((a) => a.user_id);
    await db.tx(async (tx) => {
      await tx.run('DELETE FROM statuses WHERE id = ?', [id]);
      await emit(tx, ctx, 'status.updated', id, [me.userId, ...audience], { statusId: id, ownerId: me.userId, change: 'deleted' });
    });
    ctx.relay.kick();
    if (status!.media_id) await ctx.media.release([status!.media_id]);
    return { ok: true };
  });

  app.put('/chat/status/mutes/:userId', auth, async (request) => {
    const me = caller(request);
    const { userId } = z.object({ userId: contract.id }).parse(request.params);
    const { muted } = z.object({ muted: z.boolean() }).parse(request.body);
    if (muted) await db.run('INSERT IGNORE INTO status_mutes (user_id, muted_id) VALUES (?, ?)', [me.userId, userId]);
    else await db.run('DELETE FROM status_mutes WHERE user_id = ? AND muted_id = ?', [me.userId, userId]);
    return { ok: true };
  });
}
