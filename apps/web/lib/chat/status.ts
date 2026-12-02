'use client';

import { create } from 'zustand';
import * as e2ee from '@talkie/e2ee';
import type { AttachmentRef, DeviceKey, PrivacyAudience, StatusViewer, WireStatus } from '@talkie/contracts';
import { api, ApiError, retryTemporary } from '../api';
import { realtime } from '../realtime';
import { deviceKeys, rememberKeys, senderKeys } from './keys';
import { loadConversations, loadProfiles } from './engine';
import { prepareImage, prepareVideo, primeAttachment, uploadEncrypted } from './media';
import { useChat } from './store';

export interface StatusBody extends e2ee.MessageBody {
  text?: string;
  background?: string;
  font?: number;
  attachment?: AttachmentRef;
}

export interface StatusItem extends Omit<WireStatus, 'ciphertext' | 'nonce' | 'sealedKey'> {
  body: StatusBody | null;
  viewCount?: number;
  reactionCount?: number;
  /** My reaction to someone else's update. */
  myReaction?: string | null;
}

export interface StatusGroup {
  ownerId: string;
  items: StatusItem[];
  allViewed: boolean;
  latestAt: string;
}

interface StatusState {
  loaded: boolean;
  mine: StatusItem[];
  groups: StatusGroup[];
  muted: string[];
  unavailable: number;
}

const emptyStatus: StatusState = { loaded: false, mine: [], groups: [], muted: [], unavailable: 0 };
export const useStatus = create<StatusState>(() => emptyStatus);

export const STATUS_BACKGROUNDS = ['#d97706', '#b45309', '#db2777', '#0ea5e9', '#059669', '#7c3aed', '#dc2626', '#0f172a'];
export const STATUS_FONTS = ['font-sans', 'font-serif', 'font-mono', 'italic font-semibold'];

async function decrypt(list: Array<WireStatus & { viewCount?: number; reactionCount?: number; myReaction?: string | null }>): Promise<StatusItem[]> {
  const keys = deviceKeys();
  const known = await senderKeys(list.map((s) => s.senderDeviceId)).catch(() => new Map<string, string>());
  return list.map(({ ciphertext, nonce, sealedKey, ...rest }) => {
    let body: StatusBody | null = null;
    try {
      if (keys && sealedKey && known.get(rest.senderDeviceId)) body = e2ee.open({ ciphertext, nonce, sealedKey }, known.get(rest.senderDeviceId)!, keys.pair) as StatusBody;
    } catch {}
    return { ...rest, body };
  });
}

export async function loadStatus() {
  const account = useChat.getState().me;
  if (!account) return;
  const feed = await retryTemporary(() => api<{ mine: Array<WireStatus & { viewCount: number; reactionCount?: number }>; others: Array<WireStatus & { myReaction?: string | null }>; mutedOwnerIds: string[] }>('/chat/status/feed'));
  if (useChat.getState().me !== account) return;
  const [mine, others] = await Promise.all([decrypt(feed.mine), decrypt(feed.others)]);
  if (useChat.getState().me !== account) return;
  const byOwner = new Map<string, StatusItem[]>();
  for (const item of others.filter((s) => s.body)) byOwner.set(item.ownerId, [...(byOwner.get(item.ownerId) ?? []), item]);
  const groups = [...byOwner.entries()]
    .map(([ownerId, items]) => ({ ownerId, items, allViewed: items.every((i) => i.viewed), latestAt: items.at(-1)!.createdAt }))
    .sort((a, b) => b.latestAt.localeCompare(a.latestAt));
  void loadProfiles(groups.map((g) => g.ownerId));
  useStatus.setState({ loaded: true, mine: mine.filter((item) => item.body), groups, muted: feed.mutedOwnerIds, unavailable: 0 });
  // Updates posted before this device joined (new phone, PIN restore) have no key here yet: ask their owners' phones for one.
  const locked = [...mine, ...others].filter((item) => !item.body).map((item) => item.id).sort().join(',');
  if (locked && locked !== askedFor) {
    askedFor = locked;
    void api('/chat/status/request-keys', { method: 'POST', body: {} }).catch(() => {});
  }
  if (feed.mine.length) void reshare().catch(() => {});
}

let askedFor = '';
let resharedAt = 0;

/** On the device that posted my updates: seal their keys for devices that joined later (mine and my audience's). */
async function reshare() {
  if (Date.now() - resharedAt < 5_000) return;
  resharedAt = Date.now();
  const keys = deviceKeys();
  if (!keys) return;
  const { items } = await api<{ items: Array<{ id: string; sealedKey: string; missing: e2ee.Recipient[] }> }>('/chat/status/reshare');
  const sealed = items.flatMap((item) => {
    try {
      const secret = e2ee.openSecret(item.sealedKey, keys.pair.publicKey, keys.pair);
      return [{ id: item.id, keys: e2ee.sealSecret(secret, keys.pair, item.missing) }];
    } catch {
      return [];
    }
  });
  if (sealed.length) await api('/chat/status/reshare', { method: 'POST', body: { items: sealed } });
}

/** Who sees my status, following my Status privacy choice (set in Settings → Privacy). */
async function audience(): Promise<string[]> {
  const [{ privacy }, { contacts }] = await Promise.all([
    api<{ privacy: Record<string, PrivacyAudience> }>('/users/me'),
    api<{ contacts: Array<{ id: string }> }>('/users/me/contacts'),
  ]);
  if (privacy.status === 'nobody') return [];
  // Talkie has no phone address book: "My contacts" means saved contacts plus everyone I chat with one-to-one.
  const people = new Set(contacts.map((c) => c.id));
  if (!useChat.getState().ready) await loadConversations();
  for (const conversation of Object.values(useChat.getState().conversations)) if (conversation.peerId) people.add(conversation.peerId);
  return [...people];
}

async function post(kind: 'text' | 'image' | 'video', body: StatusBody, mediaId?: string) {
  const keys = deviceKeys();
  if (!keys) throw new Error('Device keys are not ready');
  const people = await audience();
  const send = async () => {
    const { devices } = await retryTemporary(() => api<{ devices: DeviceKey[] }>('/chat/status/devices', { method: 'POST', body: { userIds: people } }));
    rememberKeys(devices);
    const sealed = e2ee.seal(body, keys.pair, devices);
    return api<{ sharedWith: number }>('/chat/status', { method: 'POST', body: { kind, ...sealed, audience: people, ...(mediaId ? { mediaId } : {}) } });
  };
  const result = await send().catch((error: unknown) => {
    if (!(error instanceof ApiError) || error.code !== 'devices_changed') throw error;
    return send();
  });
  await loadStatus();
  return result.sharedWith;
}

export const postTextStatus = (text: string, background: string, font: number) => post('text', { v: 1, text, background, font });

export async function postMediaStatus(file: File, caption: string, onProgress?: (fraction: number) => void) {
  const video = file.type.startsWith('video/');
  if (file.size > 64 * 1024 * 1024) throw new Error('Status videos can be up to 64 MB.');
  let upload: Blob = file;
  const ref: Partial<AttachmentRef> = { mime: file.type, name: file.name, size: file.size };
  if (video) Object.assign(ref, await prepareVideo(file));
  else {
    const prepared = await prepareImage(file);
    upload = prepared.blob;
    Object.assign(ref, { width: prepared.width, height: prepared.height, thumb: prepared.thumb, size: prepared.blob.size, mime: prepared.blob.type || file.type });
  }
  const uploaded = await uploadEncrypted(upload, 'status', onProgress);
  primeAttachment(uploaded.mediaId, upload);
  return post(video ? 'video' : 'image', { v: 1, ...(caption ? { text: caption } : {}), attachment: { ...(ref as AttachmentRef), ...uploaded } }, uploaded.mediaId);
}

const viewedSent = new Set<string>();
export function markViewed(item: StatusItem) {
  if (item.viewed || viewedSent.has(item.id) || item.ownerId === useChat.getState().me?.userId) return;
  viewedSent.add(item.id);
  useStatus.setState((state) => ({
    groups: state.groups.map((g) => {
      if (g.ownerId !== item.ownerId) return g;
      const items = g.items.map((i) => (i.id === item.id ? { ...i, viewed: true } : i));
      return { ...g, items, allViewed: items.every((i) => i.viewed) };
    }),
  }));
  void api(`/chat/status/${item.id}/view`, { method: 'POST', body: {} }).catch(() => viewedSent.delete(item.id));
}

function setMyReaction(id: string, reaction: string | null) {
  useStatus.setState((state) => ({
    groups: state.groups.map((g) => (g.items.some((i) => i.id === id) ? { ...g, items: g.items.map((i) => (i.id === id ? { ...i, myReaction: reaction } : i)) } : g)),
  }));
}

/** Reacts at once on screen; undone if the server refuses. */
export async function reactToStatus(item: StatusItem, reaction: string) {
  const before = item.myReaction ?? null;
  setMyReaction(item.id, reaction);
  try {
    await api(`/chat/status/${item.id}/view`, { method: 'POST', body: { reaction } });
  } catch (error) {
    setMyReaction(item.id, before);
    throw error;
  }
}

/** Who saw one of my updates, newest first; also refreshes its counts. */
export async function statusViewers(id: string): Promise<StatusViewer[]> {
  const { viewers } = await api<{ viewers: StatusViewer[] }>(`/chat/status/${id}/viewers`);
  void loadProfiles(viewers.map((v) => v.userId));
  const reactionCount = viewers.filter((v) => v.reaction).length;
  useStatus.setState((state) => ({ mine: state.mine.map((i) => (i.id === id ? { ...i, viewCount: viewers.length, reactionCount } : i)) }));
  return viewers;
}

export async function deleteStatus(id: string) {
  await api(`/chat/status/${id}`, { method: 'DELETE' });
  await loadStatus();
}

export async function muteStatus(userId: string, muted: boolean) {
  await api(`/chat/status/mutes/${userId}`, { method: 'PUT', body: { muted } });
  await loadStatus();
}

export function resetStatus() {
  useStatus.setState(emptyStatus);
}

/** Live: reload the feed when someone posts, views or deletes a status. */
export function watchStatus() {
  const socket = realtime();
  if (!socket) return;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const reload = () => {
    clearTimeout(timer);
    timer = setTimeout(() => void loadStatus().catch(() => {}), 300);
  };
  socket.on('status:update', reload);
  socket.on('connect', reload);
  return () => {
    clearTimeout(timer);
    socket.off('status:update', reload);
    socket.off('connect', reload);
  };
}
