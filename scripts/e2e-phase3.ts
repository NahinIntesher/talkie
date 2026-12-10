// Phase 3 checks (files, polls, status, photos), run by e2e-chat.ts after the messaging checks.
import * as e2ee from '@talkie/e2ee';
import type { PollBody } from '@talkie/contracts';

export interface Person {
  name: string;
  token: string;
  userId: string;
  deviceId: string;
  keys: e2ee.DeviceKeyPair;
}

type Call = <T = any>(service: 'auth' | 'users' | 'chat' | 'realtime' | 'media' | 'notify', path: string, init?: { method?: string; body?: unknown; token?: string }) => Promise<{ status: number; body: T }>;
type Check = (label: string, ok: boolean, detail?: unknown) => void;

export async function phase3(
  { call, check, mediaPort }: { call: Call; check: Check; mediaPort: number },
  people: { ayesha: Person; rafi: Person; mim: Person },
  conversationId: string,
  groupId: string,
  deviceKeys: Map<string, string>,
) {
  const { ayesha, rafi, mim } = people;
  const media = `http://127.0.0.1:${mediaPort}`;

  const upload = async (person: Person, purpose: string, bytes: Uint8Array, contentType = 'application/octet-stream') => {
    const { body: created } = await call('media', '/media/uploads', { token: person.token, body: { purpose, byteSize: bytes.length, contentType } });
    for (let index = 0, offset = 0; offset < bytes.length; index++, offset += created.partSize) {
      const response = await fetch(`${media}/media/uploads/${created.mediaId}/parts/${index}`, {
        method: 'PUT',
        headers: { 'content-type': 'application/octet-stream', authorization: `Bearer ${person.token}` },
        body: bytes.subarray(offset, offset + created.partSize),
      });
      if (!response.ok) throw new Error(`part ${index}: ${response.status} ${await response.text()}`);
    }
    return call('media', `/media/uploads/${created.mediaId}/complete`, { token: person.token, body: {} });
  };

  // Encrypted file, larger than one upload part.
  const file = new Uint8Array(9 * 1024 * 1024 + 12345).map((_, i) => (i * 7) % 256);
  const sealedFile = e2ee.encryptBytes(file);
  const uploaded = await upload(ayesha, 'message', sealedFile.data);
  check('a 9 MB encrypted file uploads in parts', uploaded.body.status === 'ready', uploaded.body);
  const mediaId = uploaded.body.mediaId as string;
  const { body: list } = await call('chat', `/chat/conversations/${conversationId}/devices`, { token: ayesha.token });
  const attachment = { mediaId, key: sealedFile.key, header: sealedFile.header, mime: 'application/pdf', name: 'report.pdf', size: file.length };
  const sent = await call('chat', `/chat/conversations/${conversationId}/messages`, {
    token: ayesha.token,
    body: { clientMessageId: e2ee.clientMessageId(), kind: 'document', mediaIds: [mediaId], ...e2ee.seal({ v: 1, text: 'The report', attachments: [attachment] }, ayesha.keys, list.devices) },
  });
  check('document message sent', sent.status === 201, sent.body);
  const { body: received } = await call('chat', `/chat/messages/${sent.body.message.id}`, { token: rafi.token });
  const body = e2ee.open(received.message, deviceKeys.get(received.message.senderDeviceId)!, rafi.keys) as unknown as { attachments: typeof attachment[] };
  const download = new Uint8Array(await (await fetch(`${media}/media/files/${body.attachments[0]!.mediaId}`, { headers: { authorization: `Bearer ${rafi.token}` } })).arrayBuffer());
  const opened = e2ee.decryptBytes(download, body.attachments[0]!.key, body.attachments[0]!.header);
  check('Rafi downloads and decrypts the file byte-for-byte', Buffer.from(opened).equals(Buffer.from(file)));
  const ranged = await fetch(`${media}/media/files/${mediaId}`, { headers: { authorization: `Bearer ${rafi.token}`, range: 'bytes=0-99' } });
  check('downloads support byte ranges (resume)', ranged.status === 206 && (await ranged.arrayBuffer()).byteLength === 100);
  const stolen = await call('chat', `/chat/conversations/${conversationId}/messages`, {
    token: rafi.token,
    body: {
      clientMessageId: e2ee.clientMessageId(),
      kind: 'image',
      mediaIds: [mediaId],
      ...e2ee.seal({ v: 1 }, rafi.keys, list.devices),
    },
  });
  check('nobody can attach someone else’s upload', stolen.status === 400, stolen.body);

  const photo = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWqQAAAAASUVORK5CYII=', 'base64');
  const album = [];
  for (const name of ['first.png', 'second.png']) {
    const sealedPhoto = e2ee.encryptBytes(photo);
    const result = await upload(ayesha, 'message', sealedPhoto.data);
    album.push({ mediaId: result.body.mediaId as string, key: sealedPhoto.key, header: sealedPhoto.header, mime: 'image/png', name, size: photo.length });
  }
  const albumSent = await call('chat', `/chat/conversations/${conversationId}/messages`, {
    token: ayesha.token,
    body: { clientMessageId: e2ee.clientMessageId(), kind: 'image', mediaIds: album.map((item) => item.mediaId),
      ...e2ee.seal({ v: 1, text: 'Two photos', attachments: album }, ayesha.keys, list.devices) },
  });
  check('a photo album is accepted as a single image message', albumSent.status === 201);
  if (albumSent.status === 201) {
    const { body: albumResponse } = await call('chat', `/chat/messages/${albumSent.body.message.id}`, { token: rafi.token });
    const decoded = e2ee.open(albumResponse.message, ayesha.keys.publicKey, rafi.keys);
    check('the recipient decrypts the album caption and photos in order', decoded.text === 'Two photos' &&
      Array.isArray(decoded.attachments) &&
      decoded.attachments.map((item) => item.mediaId).join(',') === album.map((item) => item.mediaId).join(','));
    const downloads = await Promise.all(album.map(async ({ mediaId, key, header }) => {
      const result = await fetch(`${media}/media/files/${mediaId}`, { headers: { authorization: `Bearer ${rafi.token}` } });
      return result.ok && Buffer.from(e2ee.decryptBytes(new Uint8Array(await result.arrayBuffer()), key, header)).equals(photo);
    }));
    check('the recipient can download and decrypt each album photo', downloads.every(Boolean));
  }

  // Poll in the group
  const { body: groupDevices } = await call('chat', `/chat/conversations/${groupId}/devices`, { token: ayesha.token });
  const poll = await call('chat', `/chat/conversations/${groupId}/messages`, {
    token: ayesha.token,
    body: { clientMessageId: e2ee.clientMessageId(), kind: 'poll', ...e2ee.seal({ v: 1, poll: { question: 'Where?', options: ['Sajek', 'Bandarban'], multiple: false } }, ayesha.keys, groupDevices.devices) },
  });
  const pollPath = `/chat/messages/${poll.body.message.id}`;
  const updated = e2ee.seal({ v: 1, poll: { question: 'Where should we meet?', options: ['Sajek', 'Rangamati'], multiple: false } }, ayesha.keys, groupDevices.devices);
  const wrongAuthor = await call('chat', pollPath, { method: 'PATCH', token: mim.token, body: { ...updated, pollRevision: null } });
  check('another member cannot edit a poll', wrongAuthor.status === 403, wrongAuthor.body);
  const edit = await call('chat', pollPath, { method: 'PATCH', token: ayesha.token, body: { ...updated, pollRevision: null } });
  const revision = edit.body.message?.editedAt ?? null;
  check('creator can edit an unvoted poll', edit.status === 200 && !!revision, edit.body);
  if (revision) {
    const { body: fresh } = await call('chat', pollPath, { token: rafi.token });
    const decoded = e2ee.open(fresh.message, ayesha.keys.publicKey, rafi.keys);
    check('the recipient decrypts the updated options', (decoded.poll as PollBody | undefined)?.options[1] === 'Rangamati');
    const stale = await call('chat', pollPath + '/vote', { method: 'PUT', token: rafi.token, body: { options: [1], pollRevision: null } });
    check('a vote from the old poll revision is rejected', stale.status === 409, stale.body);
  }
  await call('chat', pollPath + '/vote', { method: 'PUT', token: mim.token, body: { options: [1], pollRevision: revision } });
  await call('chat', pollPath + '/vote', { method: 'PUT', token: rafi.token, body: { options: [1], pollRevision: revision } });
  const withVotes = await call('chat', pollPath, { method: 'PATCH', token: ayesha.token, body: { ...updated, pollRevision: revision } });
  check('editing a poll with votes is blocked', withVotes.status === 409, withVotes.body);
  const { body: tally } = await call('chat', `/chat/messages/${poll.body.message.id}`, { token: ayesha.token });
  check('poll votes are counted', tally.message.pollVotes?.[0]?.option === 1 && tally.message.pollVotes[0].userIds.length === 2, tally.message.pollVotes);

  // Status
  const { body: statusDevices } = await call('chat', '/chat/status/devices', { token: ayesha.token, body: { userIds: [rafi.userId] } });
  const statusSealed = e2ee.seal({ v: 1, text: 'Good morning ☀️', background: '#5b5bf7' }, ayesha.keys, statusDevices.devices);
  const missingRecipient = await call('chat', '/chat/status', { token: ayesha.token, body: {
    kind: 'text', ...statusSealed, keys: statusSealed.keys.filter((entry) => entry.deviceId !== rafi.deviceId), audience: [rafi.userId],
  } });
  check('posting requests fresh keys instead of silently excluding a recipient', missingRecipient.status === 409, missingRecipient.body);
  const posted = await call('chat', '/chat/status', { token: ayesha.token, body: { kind: 'text', ...statusSealed, audience: [rafi.userId] } });
  check('status posted to the chosen audience', posted.status === 201 && posted.body.sharedWith === 1, posted.body);
  const { body: rafiFeed } = await call('chat', '/chat/status/feed', { token: rafi.token });
  const seenStatus = rafiFeed.others.find((st: { id: string }) => st.id === posted.body.id);
  check('Rafi sees and decrypts the status', !!seenStatus && e2ee.open(seenStatus, ayesha.keys.publicKey, rafi.keys).text === 'Good morning ☀️');
  const { body: mimFeed } = await call('chat', '/chat/status/feed', { token: mim.token });
  check('people outside the audience do not see it', !mimFeed.others.some((st: { id: string }) => st.id === posted.body.id));
  await call('users', `/users/me/blocks/${rafi.userId}`, { method: 'PUT', token: ayesha.token, body: {} });
  const blockedFeed = await call('chat', '/chat/status/feed', { token: rafi.token });
  check('blocking removes already-posted statuses from the recipient feed',
    blockedFeed.status === 200 && !blockedFeed.body.others.some((st: { id: string }) => st.id === posted.body.id));
  const blockedView = await call('chat', `/chat/status/${posted.body.id}/view`, { token: rafi.token, body: {} });
  check('a blocked recipient cannot record a new view', blockedView.status === 404);
  await call('users', `/users/me/blocks/${rafi.userId}`, { method: 'DELETE', token: ayesha.token });
  await call('chat', `/chat/status/${posted.body.id}/view`, { token: rafi.token, body: { reaction: '😍' } });
  const { body: viewers } = await call('chat', `/chat/status/${posted.body.id}/viewers`, { token: ayesha.token });
  check('Ayesha sees who viewed it', viewers.viewers[0]?.userId === rafi.userId && viewers.viewers[0]?.reaction === '😍', viewers);
  const peek = await call('chat', `/chat/status/${posted.body.id}/viewers`, { token: rafi.token });
  check('only the owner sees the viewer list', peek.status === 404);

  // Profile and group photos
  const lookupAvatar = async () => {
    const result = await call('users', '/users/lookup', { token: rafi.token, body: { ids: [ayesha.userId, mim.userId] } });
    if (result.status !== 200) throw new Error(`Profile lookup returned ${result.status}`);
    return result.body.users.find((user: { id: string }) => user.id === ayesha.userId)?.avatarUrl;
  };
  check('chat profile initially has no photo', await lookupAvatar() === null);
  const sharp = (await import('sharp')).default;
  const png = await sharp({ create: { width: 1200, height: 900, channels: 3, background: '#8b5cf6' } }).png().toBuffer();
  const avatar = await upload(ayesha, 'avatar', new Uint8Array(png), 'image/png');
  const setAvatar = await call('users', '/users/me/avatar', { method: 'PUT', token: ayesha.token, body: { mediaId: avatar.body.mediaId } });
  check('profile photo set', setAvatar.status === 200 && !!setAvatar.body.avatarUrl, setAvatar.body);
  check('chat profile lookup returns the uploaded photo on refresh', await lookupAvatar() === setAvatar.body.avatarUrl);
  await call('users', '/users/me/privacy', { method: 'PUT', token: ayesha.token, body: { settings: [{ key: 'profile_photo', audience: 'nobody' }] } });
  check('chat profile refresh respects photo privacy', await lookupAvatar() === null);
  await call('users', '/users/me/privacy', { method: 'PUT', token: ayesha.token, body: { settings: [{ key: 'profile_photo', audience: 'everyone' }] } });
  check('chat profile refresh shows the photo when shared again', await lookupAvatar() === setAvatar.body.avatarUrl);
  await call('users', '/users/me/avatar', { method: 'PUT', token: ayesha.token, body: { mediaId: null } });
  check('chat profile refresh clears a removed photo', await lookupAvatar() === null);
  const image = await fetch(`${media}/media/avatars/${avatar.body.mediaId}`);
  const meta = await sharp(Buffer.from(await image.arrayBuffer())).metadata();
  check('photo is re-encoded to a 640×640 JPEG', image.ok && meta.format === 'jpeg' && meta.width === 640 && meta.height === 640, { format: meta.format, width: meta.width });
  const notMine = await call('users', '/users/me/avatar', { method: 'PUT', token: rafi.token, body: { mediaId: avatar.body.mediaId } });
  check('cannot use someone else’s photo', notMine.status === 400);
  const groupPhoto = await upload(ayesha, 'group_avatar', new Uint8Array(png), 'image/png');
  const setGroup = await call('chat', `/chat/groups/${groupId}`, { method: 'PATCH', token: ayesha.token, body: { avatarMediaId: groupPhoto.body.mediaId } });
  check('group photo set', setGroup.status === 200 && !!setGroup.body.conversation.group.avatarUrl, setGroup.body);

  // Deleting the message removes the file
  await call('chat', `/chat/messages/${sent.body.message.id}?scope=everyone`, { method: 'DELETE', token: ayesha.token });
  const gone = await fetch(`${media}/media/files/${mediaId}`, { headers: { authorization: `Bearer ${rafi.token}` } });
  check('deleting for everyone deletes the file too', gone.status === 404);
}
