// Forwarding media and the chat backup PIN, run by e2e-chat.ts after the other phases.
import * as e2ee from '@talkie/e2ee';
import type { Person } from './e2e-phase3.ts';

type Service = 'auth' | 'users' | 'chat' | 'realtime' | 'media' | 'notify' | 'meet' | 'admin';
type Call = <T = any>(service: Service, path: string, init?: { method?: string; body?: unknown; token?: string }) => Promise<{ status: number; body: T }>;
type Check = (label: string, ok: boolean, detail?: unknown) => void;

export async function phase7(
  { call, check, mediaPort, signUp }: { call: Call; check: Check; mediaPort: number; signUp: (name: string, email: string) => Promise<Person> },
  people: { ayesha: Person; mim: Person },
  _conversationId: string,
  _groupId: string,
) {
  const { ayesha, mim: rafi } = people;
  const media = `http://127.0.0.1:${mediaPort}`;
  const { body: room } = await call('chat', '/chat/groups', { token: ayesha.token, body: { name: 'Forwarding', memberIds: [people.mim.userId] } });
  const conversationId = room.conversation.id as string;
  const groupId = conversationId;

  // ───────── Forward a photo ─────────
  const bytes = new Uint8Array(70_000).map((_, i) => (i * 13) % 256);
  const sealed = e2ee.encryptBytes(bytes);
  const { body: created } = await call('media', '/media/uploads', { token: ayesha.token, body: { purpose: 'message', byteSize: sealed.data.length, contentType: 'image/jpeg' } });
  await fetch(`${media}/media/uploads/${created.mediaId}/parts/0`, { method: 'PUT', headers: { 'content-type': 'application/octet-stream', authorization: `Bearer ${ayesha.token}` }, body: sealed.data });
  await call('media', `/media/uploads/${created.mediaId}/complete`, { token: ayesha.token, body: {} });
  const attachment = { mediaId: created.mediaId as string, key: sealed.key, header: sealed.header, mime: 'image/jpeg', size: bytes.length };
  const { body: devices } = await call('chat', `/chat/conversations/${conversationId}/devices`, { token: ayesha.token });
  const original = await call('chat', `/chat/conversations/${conversationId}/messages`, {
    token: ayesha.token,
    body: { clientMessageId: e2ee.clientMessageId(), kind: 'image', ...e2ee.seal({ v: 1, attachments: [attachment] }, ayesha.keys, devices.devices), mediaIds: [attachment.mediaId] },
  });
  check('photo sent for forwarding', original.status === 201, original.body);

  const notMine = await call('chat', `/chat/conversations/${groupId}/messages`, {
    token: rafi.token,
    body: { clientMessageId: e2ee.clientMessageId(), kind: 'image', ...e2ee.seal({ v: 1, attachments: [attachment] }, rafi.keys, devices.devices), mediaIds: [attachment.mediaId] },
  });
  check('someone else’s file cannot be attached directly', notMine.status === 400);

  const copy = await call('media', `/media/files/${attachment.mediaId}/forward`, { token: rafi.token, body: {} });
  check('a received file is copied for forwarding', copy.status === 201 && copy.body.mediaId !== attachment.mediaId, copy.body);
  const { body: groupDevices } = await call('chat', `/chat/conversations/${groupId}/devices`, { token: rafi.token });
  const forwarded = await call('chat', `/chat/conversations/${groupId}/messages`, {
    token: rafi.token,
    body: {
      clientMessageId: e2ee.clientMessageId(),
      kind: 'image',
      forwardedCount: 1,
      ...e2ee.seal({ v: 1, attachments: [{ ...attachment, mediaId: copy.body.mediaId }] }, rafi.keys, groupDevices.devices),
      mediaIds: [copy.body.mediaId],
    },
  });
  check('the copy is sent as a forwarded photo', forwarded.status === 201 && forwarded.body.message.forwardedCount === 1, forwarded.body);
  const download = await fetch(`${media}/media/files/${copy.body.mediaId}`, { headers: { authorization: `Bearer ${ayesha.token}` } });
  const opened = e2ee.decryptBytes(new Uint8Array(await download.arrayBuffer()), attachment.key, attachment.header);
  check('the forwarded copy opens with the original key', opened.length === bytes.length && opened.every((b, i) => b === bytes[i]));

  // ───────── Backup PIN ─────────
  // A fresh account: its first device manages the PIN, a second device restores with it.
  const email = `noor.${Date.now()}@example.com`;
  const owner = await signUp('noor', email);
  const extraDevice = await signUp('noor', email);
  const code = e2ee.newRecoveryCode();
  const recovery = e2ee.recoveryPair(code);
  const salt = e2ee.newPinSalt();
  const notFirst = await call('chat', '/chat/history/pin/prepare', { token: extraDevice.token, body: { salt } });
  check('only the first device may set the PIN', notFirst.status === 403, notFirst.body);
  const status0 = await call('chat', '/chat/history/pin', { token: owner.token });
  check('no PIN at first; the first device may manage it', status0.body.pin === null && status0.body.canManage === true, status0.body);
  const prepared = await call('chat', '/chat/history/pin/prepare', { token: owner.token, body: { salt } });
  const keys = e2ee.pinKeys('482916', salt);
  const saved = await call('chat', '/chat/history/pin', {
    method: 'PUT',
    token: owner.token,
    body: { salt, authKey: keys.authKey, wrapped: e2ee.wrapRecovery(code, keys.wrapSeed, prepared.body.serverKey), identityKey: recovery.publicKey },
  });
  check('PIN saved with the recovery key', saved.status === 200 && saved.body.backup?.identityKey === recovery.publicKey, saved.body);

  const status1 = await call('chat', '/chat/history/pin', { token: extraDevice.token });
  check('another device sees the PIN', status1.body.pin?.salt === salt && status1.body.canManage === false, status1.body);
  const wrong = await call('chat', '/chat/history/pin/unlock', { token: extraDevice.token, body: { authKey: e2ee.pinKeys('000000', salt).authKey } });
  check('a wrong PIN is refused and counted', wrong.status === 400 && wrong.body.error?.details?.attemptsLeft === 9, wrong.body);
  const right = await call('chat', '/chat/history/pin/unlock', { token: extraDevice.token, body: { authKey: e2ee.pinKeys('482916', salt).authKey } });
  const unwrapped = right.status === 200 ? e2ee.unwrapRecovery(right.body.wrapped, e2ee.pinKeys('482916', salt).wrapSeed, right.body.serverKey) : null;
  check('the right PIN gives back the recovery key', unwrapped === code, right.body);
  const reset = await call('chat', '/chat/history/pin', { token: extraDevice.token });
  check('a correct PIN resets the attempt count', reset.body.pin?.attemptsLeft === 10, reset.body);
}
