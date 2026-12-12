'use client';

import type { ConversationSummary, DeviceKey, MemberInfo, Receipts, WireMessage } from '@talkie/contracts';
import * as e2ee from '@talkie/e2ee';
import { api, ApiError, refreshSession, retryTemporary } from '../api';
import { connectRealtime, disconnectRealtime, onConnectionState, realtime, renewRealtimeToken } from '../realtime';
import { deviceKeys, ensureDeviceKeys, forgetDeviceKeys, isKeyOwner, rememberKeys, senderKeys } from './keys';
import { hasExpired, pinExpired, resetChat, useChat, type ChatMessage, type ChatPin, type Profile, type Thread } from './store';
import { attachmentMime, clearAttachmentCache, kindOf, prepareImage, prepareVideo, primeAttachment, uploadEncrypted } from './media';
import type { AttachmentRef, LinkPreview, MessageKind, PinDuration, PollBody } from '@talkie/contracts';
import { allowMessageAlert, findMentions, previewUrl, readLinkPreview, type MentionAlert } from '@talkie/contracts';
import { createLinkPreview } from './link-preview';
import { groupMentionAliases } from './mentions';
import { loadNotificationPreferences } from '../notification-preferences';

/**
 * The chat engine: loads conversations, decrypts and sends messages, and keeps everything current from live
 * events. Components read the store; they call these functions to act.
 */

const set = useChat.setState;
const get = useChat.getState;
const deviceCache = new Map<string, DeviceKey[]>();
const olderPages = new Map<string, Promise<boolean>>();
const catchUps = new Map<string, { task: Promise<void>; rerun: boolean }>();
const readSent = new Map<string, string>();
const deliveredSent = new Map<string, string>();
const messageChanges = new Map<string, string | null>();
const pinReloads = new Map<string, symbol>();
let started = false;
let startupGeneration = 0;
let cleanup: Array<() => void> = [];

const newer = (a: string, b: string) => BigInt(a) > BigInt(b);
const messageOrder = (a: ChatMessage, b: ChatMessage) =>
  a.local ? (b.local ? 0 : 1) : b.local ? -1 : a.id === b.id ? 0 : newer(a.id, b.id) ? 1 : -1;

function visibleMessage(message: ChatMessage): ChatMessage | null {
  if (hasExpired(message.expiresAt, Date.now())) return null;
  const deletedAt = messageChanges.get(message.id);
  if (deletedAt === undefined) return message;
  if (deletedAt === null) return null;
  return { ...message, deletedAt, body: null, ciphertext: null, nonce: null, sealedKey: null,
    systemEvent: null, replyToId: null, forwardedCount: 0, unreadable: undefined, starred: false, reactions: [], pollVotes: [] };
}

// ───────── Decryption ─────────

async function decrypt(messages: WireMessage[]): Promise<ChatMessage[]> {
  const keys = deviceKeys();
  const sealed = messages.filter((m) => m.ciphertext && m.sealedKey);
  const wrappers = new Set(sealed.flatMap((m) => m.keySenderDeviceId ? [m.keySenderDeviceId] : []));
  const senders = sealed.map((m) => m.keySenderDeviceId ?? m.senderDeviceId);
  const known = senders.length ? await senderKeys(senders, wrappers).catch(() => senderKeys([])) : new Map<string, string>();
  return messages.map((message) => {
    if (!message.ciphertext || message.deletedAt || message.kind === 'system') return { ...message, body: null };
    if (!message.sealedKey || !keys) return { ...message, body: null, unreadable: 'not_for_this_device' };
    const wrap = message.keySenderDeviceId;
    const owner = get().me?.userId;
    const senderKey = wrap && (!owner || !isKeyOwner(wrap, owner)) ? undefined : known.get(wrap ?? message.senderDeviceId);
    if (!senderKey) return { ...message, body: null, unreadable: 'failed' };
    try {
      return { ...message, body: e2ee.open({ ciphertext: message.ciphertext, nonce: message.nonce!, sealedKey: message.sealedKey }, senderKey, keys.pair) };
    } catch {
      return { ...message, body: null, unreadable: 'failed' };
    }
  });
}

// ───────── Profiles ─────────

let profileRequests = new Set<string>();
/** Messages you starred, newest star first, across all chats. */
export async function loadStarred(): Promise<ChatMessage[]> {
  const { messages } = await retryTemporary(() => api<{ messages: WireMessage[] }>('/chat/starred'));
  const list = await decrypt(messages);
  void loadProfiles([...new Set(list.map((m) => m.senderId))]);
  return list;
}

export async function loadProfiles(userIds: string[], { refresh = false } = {}) {
  const pending = profileRequests;
  const requested = [...new Set(userIds)].filter((id) => (refresh || !get().profiles[id]) && !pending.has(id));
  if (!requested.length) return;
  requested.forEach((id) => pending.add(id));
  try {
    for (let offset = 0; offset < requested.length && pending === profileRequests; offset += 50) {
      const ids = requested.slice(offset, offset + 50);
      const records = await retryTemporary(() => api<{ users: Profile[] }>('/users/lookup', { method: 'POST', body: { ids } })).then(({ users }) => {
        const byId = new Map(users.map((user) => [user.id, user]));
        return new Map(ids.map((id) => [id, byId.get(id) ?? null]));
      }).catch(async (error: unknown) => {
        const records = new Map<string, Profile | null>();
        if (!(error instanceof ApiError) || error.status !== 404) return records;
        for (const id of ids) {
          if (pending !== profileRequests) break;
          try {
            const { user } = await api<{ user: Profile }>(`/users/${id}`);
            records.set(id, user);
          } catch (error) {
            if (error instanceof ApiError && error.status === 404) records.set(id, null);
          }
        }
        return records;
      });
      if (records.size && pending === profileRequests) set((state) => {
        const profiles = { ...state.profiles };
        for (const [id, user] of records) {
          if (user) profiles[id] = user;
          else delete profiles[id];
        }
        return { profiles };
      });
    }
  } finally {
    requested.forEach((id) => pending.delete(id));
  }
}

export async function refreshProfile(userId: string) {
  const generation = startupGeneration;
  const { user } = await api<{ user: Profile }>(`/users/${userId}`);
  if (generation === startupGeneration) set((state) => ({ profiles: { ...state.profiles, [userId]: user } }));
  return user;
}

// ───────── Conversations ─────────

async function storeSummaries(summaries: ConversationSummary[], replace = false, generation = startupGeneration) {
  if (generation !== startupGeneration) return;
  const lasts = await decrypt(summaries.map((s) => s.lastMessage).filter((m): m is WireMessage => !!m));
  if (generation !== startupGeneration) return;
  const lastBy = new Map(lasts.map((m) => [m.id, m]));
  set((state) => {
    const conversations = replace ? {} : { ...state.conversations };
    const receipts = { ...state.receipts };
    const viewing = typeof document !== 'undefined' && document.visibilityState === 'visible' ? state.activeId : null;
    for (const summary of summaries) {
      const last = summary.lastMessage ? visibleMessage(lastBy.get(summary.lastMessage.id) ?? { ...summary.lastMessage, body: null }) : null;
      // The chat on screen is being read right now; a summary fetched a moment earlier must not bring back its badge.
      const read = summary.id === viewing ? { unreadCount: 0, markedUnread: false } : {};
      conversations[summary.id] = { ...summary, ...read, lastMessage: last, lastBody: last?.body ?? null };
      receipts[summary.id] = summary.receipts;
    }
    return { conversations, receipts };
  });
  const people = summaries.flatMap((s) => [s.peerId, s.lastMessage?.senderId]).filter((id): id is string => !!id);
  void loadProfiles(people, { refresh: replace });
  watchPresence();
}

export async function loadConversations() {
  const generation = startupGeneration;
  const conversations = new Map<string, ConversationSummary>();
  let cursor: string | null = null;
  do {
    const query = cursor ? `?cursor=${encodeURIComponent(cursor)}` : '';
    const page: { conversations: ConversationSummary[]; nextCursor?: string | null } = await retryTemporary(() => api(`/chat/conversations${query}`));
    if (generation !== startupGeneration) return;
    for (const conversation of page.conversations) if (!conversations.has(conversation.id)) conversations.set(conversation.id, conversation);
    if (cursor && page.nextCursor === cursor) throw new Error('Conversation cursor did not advance');
    cursor = page.nextCursor ?? null;
  } while (cursor);
  await storeSummaries([...conversations.values()], true, generation);
}

async function reloadConversation(conversationId: string) {
  const generation = startupGeneration;
  const request = Symbol();
  pinReloads.set(conversationId, request);
  try {
    const data = await retryTemporary(() => api<{ conversation: ConversationSummary; members: MemberInfo[]; pinnedMessageIds: string[]; pinnedMessages?: { message: WireMessage; expiresAt: string | null }[] }>(
      `/chat/conversations/${conversationId}`, { signal: AbortSignal.timeout(10_000) },
    ));
    const messages = data.pinnedMessages ? await decrypt(data.pinnedMessages.map((pin) => pin.message)) : null;
    if (generation !== startupGeneration) return null;
    await storeSummaries([data.conversation], false, generation);
    if (generation !== startupGeneration) return null;
    const pins: ChatPin[] = messages
      ? messages.flatMap((message, index) => message.deletedAt || messageChanges.has(message.id) ? [] : [
          { id: message.id, message, expiresAt: data.pinnedMessages![index]!.expiresAt },
        ])
      : data.pinnedMessageIds.filter((id) => !messageChanges.has(id)).map((id) => ({ id, message: null, expiresAt: null }));
    set((state) => ({
      members: { ...state.members, [conversationId]: data.members },
      ...(pinReloads.get(conversationId) === request ? { pins: { ...state.pins, [conversationId]: pins } } : {}),
    }));
    void loadProfiles(data.members.map((m) => m.userId));
    deviceCache.delete(conversationId);
    return data;
  } catch (error) {
    if (generation === startupGeneration && error instanceof ApiError && error.status === 404) forgetConversation(conversationId);
    return null;
  } finally {
    if (pinReloads.get(conversationId) === request) pinReloads.delete(conversationId);
  }
}

/** Removes a chat from this device's list (it was deleted, or is gone). */
function forgetConversation(conversationId: string) {
  olderPages.delete(conversationId);
  catchUps.delete(conversationId);
  pinReloads.delete(conversationId);
  set((state) => {
    const conversations = { ...state.conversations };
    const threads = { ...state.threads };
    const pins = { ...state.pins };
    delete conversations[conversationId];
    delete threads[conversationId];
    delete pins[conversationId];
    return { conversations, threads, pins, activeId: state.activeId === conversationId ? null : state.activeId };
  });
}

/** "Delete chat": clears it for me and removes it from my list until someone writes again. */
export async function deleteConversation(conversationId: string) {
  await api(`/chat/conversations/${conversationId}`, { method: 'DELETE' });
  forgetConversation(conversationId);
}

export async function clearConversation(conversationId: string) {
  await api(`/chat/conversations/${conversationId}/clear`, { method: 'POST' });
  olderPages.delete(conversationId);
  catchUps.delete(conversationId);
  pinReloads.delete(conversationId);
  set((state) => {
    const threads = { ...state.threads };
    delete threads[conversationId];
    return { threads, pins: { ...state.pins, [conversationId]: [] } };
  });
  await loadOlder(conversationId, true);
}

export async function openConversation(conversationId: string | null) {
  set({ activeId: conversationId });
  if (!conversationId) return;
  const summary = reloadConversation(conversationId);
  if (get().threads[conversationId]?.loaded) {
    void loadNewer(conversationId);
    void loadOlder(conversationId, true);
  }
  else await loadOlder(conversationId, true);
  if (!await summary && get().activeId === conversationId && !get().conversations[conversationId]) {
    updateThread(conversationId, { pageFailed: true });
  }
  markRead(conversationId);
}

export function loadOlder(conversationId: string, initial = false): Promise<boolean> {
  const pending = olderPages.get(conversationId);
  if (pending) return pending;
  const thread = get().threads[conversationId] ?? { items: [], hasMore: false, loaded: false };
  const oldest = thread.items.find((m) => !m.local)?.id;
  if (!initial && (!thread.hasMore || !oldest)) return Promise.resolve(false);
  const before = initial ? '' : `&before=${oldest}`;
  const request: Promise<boolean> = loadPage(conversationId, `limit=50${before}`, () => olderPages.get(conversationId) === request, before ? 'older' : 'initial')
    .then(() => true, () => {
      if (olderPages.get(conversationId) === request) updateThread(conversationId, { pageFailed: true });
      return false;
    }).finally(() => {
      if (olderPages.get(conversationId) !== request) return;
      olderPages.delete(conversationId);
      updateThread(conversationId, { loadingPage: false });
    });
  olderPages.set(conversationId, request);
  updateThread(conversationId, { loadingPage: true, pageFailed: false });
  return request;
}

function updateThread(conversationId: string, patch: Partial<Thread>) {
  set((state) => ({
    threads: { ...state.threads, [conversationId]: { ...(state.threads[conversationId] ?? { items: [], hasMore: false, loaded: false }), ...patch } },
  }));
}

async function loadPage(conversationId: string, query: string, currentRequest: () => boolean, kind: 'initial' | 'older' | 'newer'): Promise<string | undefined> {
  const previous = kind === 'initial' ? new Set(get().threads[conversationId]?.items.filter((m) => !m.local).map((m) => m.id)) : null;
  const page = await retryTemporary(() => api<{ messages: WireMessage[]; receipts: Receipts; hasMore: boolean }>(
    `/chat/conversations/${conversationId}/messages?${query}`, { signal: AbortSignal.timeout(12_000) },
  ));
  if (!currentRequest()) return;
  const decrypted = await decrypt(page.messages);
  if (!currentRequest()) return;
  void loadProfiles(decrypted.map((m) => m.senderId));
  set((state) => {
    const current = state.threads[conversationId]!;
    const byId = new Map(current.items.map((m) => [m.id, m]));
    if (previous) {
      const incoming = new Set(page.messages.map((m) => m.id));
      const oldest = page.messages[0]?.id;
      for (const id of previous) {
        if (!incoming.has(id) && (!page.hasMore || (oldest && !newer(oldest, id)))) byId.delete(id);
      }
    }
    const visible = decrypted.map(visibleMessage).filter((m): m is ChatMessage => !!m);
    for (const message of visible) {
      const known = byId.get(message.id);
      if (!known?.body || !message.unreadable || known.editedAt !== message.editedAt) byId.set(message.id, message);
    }
    const items = [...byId.values()].sort(messageOrder);
    const newest = visible.at(-1);
    const oldest = items.find((m) => !m.local)?.id;
    const summary = state.conversations[conversationId];
    const conversations = newest && summary && (!summary.lastMessage || newer(newest.id, summary.lastMessage.id))
      ? { ...state.conversations, [conversationId]: { ...summary, lastMessage: newest, lastBody: newest.body } }
      : state.conversations;
    const hasMore = kind === 'older' || (kind === 'initial' && (!current.loaded || decrypted[0]?.id === oldest)) ? page.hasMore : current.hasMore;
    const lastSynced = page.messages.at(-1)?.id;
    const latestSyncedId = (kind === 'newer' || !current.latestSyncedId) && kind !== 'older' && lastSynced ? lastSynced : current.latestSyncedId;
    return { conversations, threads: { ...state.threads, [conversationId]: { ...current, items, hasMore, latestSyncedId, loaded: true } }, receipts: { ...state.receipts, [conversationId]: page.receipts } };
  });
  acknowledgeDelivery(conversationId);
  return page.hasMore ? decrypted.at(-1)?.id : undefined;
}

async function loadNewer(conversationId: string) {
  const pending = catchUps.get(conversationId);
  if (pending) {
    pending.rerun = true;
    return pending.task;
  }
  const currentRequest = (): boolean => catchUps.get(conversationId) === job;
  const job: { task: Promise<void>; rerun: boolean } = {
    rerun: false,
    task: Promise.resolve().then(async () => {
      try {
        do {
          job.rerun = false;
          await olderPages.get(conversationId);
          if (!currentRequest()) return;
          let cursor = get().threads[conversationId]?.latestSyncedId;
          if (!cursor) {
            await loadOlder(conversationId, true);
            continue;
          }
          while (cursor && currentRequest()) {
            cursor = await loadPage(conversationId, `after=${cursor}&limit=100`, currentRequest, 'newer');
          }
        } while (job.rerun && currentRequest());
      } catch {
        // Retain the visible history and retry on reconnect or the next event.
      } finally {
        if (currentRequest()) catchUps.delete(conversationId);
      }
    }),
  };
  catchUps.set(conversationId, job);
  return job.task;
}

// ───────── Receipts ─────────

function latestFromOthers(conversationId: string): string | null {
  const me = get().me?.userId;
  const thread = get().threads[conversationId];
  const fromThread = [...(thread?.items ?? [])].reverse().find((m) => !m.local && m.senderId !== me)?.id;
  const summary = get().conversations[conversationId]?.lastMessage;
  const fromSummary = summary && summary.senderId !== me ? summary.id : null;
  if (fromThread && fromSummary) return newer(fromThread, fromSummary) ? fromThread : fromSummary;
  return fromThread ?? fromSummary;
}

/** A chat you read (here or on another device) takes its notifications with it, as in WhatsApp. */
function clearNotifications(conversationId: string) {
  if (typeof navigator === 'undefined' || !('serviceWorker' in navigator)) return;
  void navigator.serviceWorker.getRegistrations().then((registrations) => Promise.all(registrations.map(async (registration) => {
    for (const notice of await registration.getNotifications({ tag: conversationId })) notice.close();
  }))).catch(() => {});
}

export function markRead(conversationId: string) {
  if (typeof document !== 'undefined' && document.visibilityState !== 'visible') return;
  if (get().activeId !== conversationId) return;
  const latest = latestFromOthers(conversationId);
  const summary = get().conversations[conversationId];
  if (!summary?.active && summary) return;
  if (summary && (summary.unreadCount > 0 || summary.markedUnread))
    set((state) => ({ conversations: { ...state.conversations, [conversationId]: { ...summary, unreadCount: 0, markedUnread: false } } }));
  clearNotifications(conversationId);
  if (!latest || (readSent.get(conversationId) && !newer(latest, readSent.get(conversationId)!))) return;
  readSent.set(conversationId, latest);
  void api(`/chat/conversations/${conversationId}/read`, { method: 'POST', body: { messageId: latest } }).catch(() => readSent.delete(conversationId));
}

function acknowledgeDelivery(conversationId: string) {
  const latest = latestFromOthers(conversationId);
  if (!latest || (deliveredSent.get(conversationId) && !newer(latest, deliveredSent.get(conversationId)!))) return;
  deliveredSent.set(conversationId, latest);
  void api(`/chat/conversations/${conversationId}/delivered`, { method: 'POST', body: { messageId: latest } }).catch(() => deliveredSent.delete(conversationId));
}

// ───────── Sending ─────────

async function devicesFor(conversationId: string, fresh: boolean, signal: AbortSignal): Promise<DeviceKey[]> {
  signal.throwIfAborted();
  if (!fresh && deviceCache.has(conversationId)) return deviceCache.get(conversationId)!;
  const { devices } = await retryTemporary(() => api<{ devices: DeviceKey[] }>(
    `/chat/conversations/${conversationId}/devices${fresh ? '?fresh=1' : ''}`, { signal: AbortSignal.any([signal, AbortSignal.timeout(12_000)]) },
  ));
  signal.throwIfAborted();
  deviceCache.set(conversationId, devices);
  rememberKeys(devices);
  return devices;
}

/** Encrypts for every device and posts; re-encrypts once if someone linked or removed a device meanwhile. */
async function sealAndPost<T>(conversationId: string, body: e2ee.MessageBody, post: (sealed: e2ee.Sealed) => Promise<T>, signal = sendScope.signal): Promise<T> {
  signal.throwIfAborted();
  const keys = deviceKeys();
  if (!keys) throw new Error('Device keys are not ready');
  const recipients = (devices: DeviceKey[]) => {
    const list = devices.map((d) => ({ deviceId: d.deviceId, identityKey: d.identityKey }));
    if (!list.some((d) => d.deviceId === keys.deviceId)) list.push({ deviceId: keys.deviceId, identityKey: keys.pair.publicKey });
    return list;
  };
  try {
    return await post(e2ee.seal(body, keys.pair, recipients(await devicesFor(conversationId, false, signal))));
  } catch (error) {
    if (!(error instanceof ApiError) || error.code !== 'devices_changed') throw error;
    const devices = (error.details?.devices as DeviceKey[] | undefined) ?? (await devicesFor(conversationId, true, signal));
    signal.throwIfAborted();
    deviceCache.set(conversationId, devices);
    rememberKeys(devices);
    return post(e2ee.seal(body, keys.pair, recipients(devices)));
  }
}

function upsertMessage(conversationId: string, message: ChatMessage, replaceId?: string) {
  const visible = visibleMessage(message);
  if (!visible) return;
  message = visible;
  set((state) => {
    const thread = state.threads[conversationId] ?? { items: [], hasMore: false, loaded: false };
    const items = thread.items.filter((m) => m.id !== message.id && m.id !== replaceId);
    items.push(message);
    items.sort(messageOrder);
    const summary = state.conversations[conversationId];
    const isLatest = !message.local && (!summary?.lastMessage || !newer(summary.lastMessage.id, message.id));
    return {
      threads: { ...state.threads, [conversationId]: { ...thread, items } },
      conversations: summary && isLatest ? { ...state.conversations, [conversationId]: { ...summary, lastMessage: message, lastBody: message.body } } : state.conversations,
    };
  });
}

interface SendOptions {
  replyToId?: string;
  local?: ChatMessage;
  forwardedCount?: number;
  /** Runs before posting (e.g. uploads); returns body additions and the uploaded media ids. */
  prepare?: (localId: string, signal: AbortSignal) => Promise<{ body?: Partial<e2ee.MessageBody>; mediaIds?: string[] }>;
  signal?: AbortSignal;
}

let sendScope = new AbortController();
const uploadRetries = new Map<string, NonNullable<SendOptions['prepare']>>();

/** Shows the message at once, prepares (uploads) if needed, encrypts for every device and posts it. */
async function sendMessage(conversationId: string, kind: Exclude<MessageKind, 'system' | 'call'>, body: e2ee.MessageBody, options: SendOptions = {}) {
  const signal = options.signal ?? sendScope.signal;
  signal.throwIfAborted();
  const me = get().me!;
  const text = body.text ?? '';
  const mentions = text.includes('@') ? findMentions(text, groupMentionAliases(get(), conversationId)).slice(0, 256) : undefined;
  const mentionIds = !options.forwardedCount && mentions ? [...new Set(mentions.map((mention) => mention.userId))] : [];
  const { mentions: _oldMentions, ...content } = body;
  body = mentions ? { ...content, mentions } : content;
  const clientMessageId = options.local?.id.slice(6) ?? e2ee.clientMessageId();
  const localId = `local:${clientMessageId}`;
  const optimistic: ChatMessage = options.local
    ? { ...options.local, local: 'sending' }
    : {
        id: localId,
        conversationId,
        senderId: me.userId,
        senderDeviceId: me.deviceId,
        kind,
        ciphertext: null,
        nonce: null,
        sealedKey: null,
        systemEvent: null,
        replyToId: options.replyToId ?? null,
        forwardedCount: options.forwardedCount ?? 0,
        editedAt: null,
        deletedAt: null,
        expiresAt: null,
        createdAt: new Date().toISOString(),
        reactions: [],
        starred: false,
        body,
        local: 'sending',
      };
  upsertMessage(conversationId, optimistic);
  try {
    const prepared = options.prepare ? await options.prepare(localId, signal) : {};
    signal.throwIfAborted();
    const finalBody = { ...body, ...prepared.body } as e2ee.MessageBody;
    const { message } = await sealAndPost(conversationId, finalBody, (sealed) =>
      retryTemporary(() => api<{ message: WireMessage }>(`/chat/conversations/${conversationId}/messages`, {
        method: 'POST',
        signal: AbortSignal.any([signal, AbortSignal.timeout(15_000)]),
        body: { clientMessageId, kind, ...sealed, mediaIds: prepared.mediaIds ?? [], forwardedCount: optimistic.forwardedCount,
          ...(mentionIds.length ? { mentionIds } : {}), ...(optimistic.replyToId ? { replyToId: optimistic.replyToId } : {}) },
      })), signal,
    );
    signal.throwIfAborted();
    upsertMessage(conversationId, { ...message, body: finalBody }, localId);
    uploadRetries.delete(localId);
    readSent.set(conversationId, message.id);
    setProgress(localId, null);
  } catch (error) {
    if (!signal.aborted) {
      if (options.prepare) uploadRetries.set(localId, options.prepare);
      upsertMessage(conversationId, { ...optimistic, local: 'failed' });
      setProgress(localId, null);
    }
    throw error;
  }
}

export function canRetrySend(message: ChatMessage) {
  return message.local === 'failed' && (message.kind === 'text' || uploadRetries.has(message.id));
}

export async function retrySend(message: ChatMessage) {
  const current = get().threads[message.conversationId]?.items.find((item) => item.id === message.id);
  if (!current?.body || !canRetrySend(current) || current.kind === 'system' || current.kind === 'call') return;
  await sendMessage(current.conversationId, current.kind, current.body, { local: current, prepare: uploadRetries.get(current.id) });
}

export function discardFailed(message: ChatMessage) {
  const thread = get().threads[message.conversationId];
  if (!thread?.items.some((item) => item.id === message.id && item.local === 'failed')) return;
  uploadRetries.delete(message.id);
  updateThread(message.conversationId, { items: thread.items.filter((item) => item.id !== message.id) });
}

function setProgress(localId: string, value: number | null) {
  set((state) => {
    const uploads = { ...state.uploads };
    if (value === null) delete uploads[localId];
    else uploads[localId] = value;
    return { uploads };
  });
}

export async function sendText(conversationId: string, text: string, replyToId?: string, local?: ChatMessage, composedPreview?: LinkPreview | null) {
  if (local && local.kind !== 'text') throw new Error('Choose the file again to resend it.');
  const ready = new TextEncoder().encode(text).length <= 24_000 ? readLinkPreview(composedPreview, text) : undefined;
  await sendMessage(conversationId, 'text', { v: 1, text, ...(ready ? { linkPreview: ready } : {}) }, {
    replyToId, local,
    prepare: !ready && composedPreview !== null && previewUrl(text) ? async (_id, signal) => {
      const linkPreview = await createLinkPreview(text, signal);
      return linkPreview ? { body: { linkPreview } } : {};
    } : undefined,
  });
}

const FORWARDABLE = new Set(['text', 'image', 'video', 'document', 'audio', 'voice', 'sticker', 'location', 'contact']);

/** Whether a message can be forwarded (opened here, not a poll, call or system event). */
export function canForward(message: ChatMessage): boolean {
  return !message.deletedAt && !message.local && !!message.body && FORWARDABLE.has(message.kind);
}

/**
 * Forwards text or media. Files are copied on the server (still encrypted) so the forward keeps working if the
 * original is deleted; the file keys travel inside the new encrypted message.
 */
export async function forwardMessage(conversationId: string, message: ChatMessage) {
  if (!canForward(message)) return;
  const { replyTo: _reply, replyMediaId: _replyMedia, ...body } = message.body!;
  const attachments = (Array.isArray(body.attachments) ? body.attachments : []) as Array<{ mediaId: string } & Record<string, unknown>>;
  const forwardedCount = Math.min(255, message.forwardedCount + 1);
  const kind = message.kind as Exclude<MessageKind, 'system' | 'call'>;
  if (!attachments.length) return sendMessage(conversationId, kind, body, { forwardedCount });
  await sendMessage(conversationId, kind, body, {
    forwardedCount,
    prepare: async () => {
      const copies = [];
      for (const attachment of attachments) {
        const { mediaId } = await retryTemporary(() => api<{ mediaId: string }>(`/media/files/${attachment.mediaId}/forward`, { method: 'POST', body: {} }));
        copies.push({ ...attachment, mediaId });
      }
      return { body: { attachments: copies }, mediaIds: copies.map((copy) => copy.mediaId) };
    },
  });
}

/** @deprecated Use forwardMessage. */
export const forwardText = forwardMessage;

/** Photos, videos, documents and voice notes: encrypted on this device, uploaded, then sent. */
async function prepareFile(
  file: File | Blob,
  options: { caption?: string; replyToId?: string; hd?: boolean; voice?: { durationMs: number; waveform: number[] }; name?: string } = {},
) {
  const named = file instanceof File ? file : new File([file], options.name ?? 'voice-note', { type: file.type });
  const kind = options.voice ? 'voice' : kindOf(named);
  const ref: Partial<AttachmentRef> = { mime: attachmentMime(named), name: named.name, size: named.size };
  let upload: Blob = named;
  if (options.voice) Object.assign(ref, { durationMs: options.voice.durationMs, waveform: options.voice.waveform });
  else if (kind === 'image') {
    const prepared = await prepareImage(named, options.hd);
    upload = prepared.blob;
    Object.assign(ref, { width: prepared.width, height: prepared.height, thumb: prepared.thumb, size: prepared.blob.size, mime: prepared.blob.type || named.type });
  } else if (kind === 'video') Object.assign(ref, await prepareVideo(named));
  // The bubble shows the local file right away, before the upload finishes.
  const preview: AttachmentRef = { ...(ref as AttachmentRef), mediaId: `local-${Math.random().toString(36).slice(2)}`, key: '', header: '' };
  return { kind, preview, upload };
}

async function sendPreparedFiles(conversationId: string, files: Awaited<ReturnType<typeof prepareFile>>[], options: { caption?: string; replyToId?: string }, signal: AbortSignal) {
  signal.throwIfAborted();
  for (const file of files) primeAttachment(file.preview, file.upload);
  const attachments: AttachmentRef[] = [];
  const kind = files.length > 1 && files.some((file) => file.kind === 'image') ? 'image' : files[0]!.kind;
  await sendMessage(conversationId, kind, { v: 1, ...(options.caption ? { text: options.caption } : {}), attachments: files.map((file) => file.preview) }, {
    replyToId: options.replyToId,
    signal,
    prepare: async (localId) => {
      setProgress(localId, attachments.length / files.length);
      for (const { preview, upload } of files.slice(attachments.length)) {
        const uploaded = await uploadEncrypted(upload, 'message', (fraction) => {
          if (!signal.aborted) setProgress(localId, (attachments.length + fraction) / files.length);
        }, signal);
        signal.throwIfAborted();
        primeAttachment(uploaded, upload);
        attachments.push({ ...preview, ...uploaded });
      }
      return { body: { attachments }, mediaIds: attachments.map((item) => item.mediaId) };
    },
  });
}

export async function sendFile(
  conversationId: string,
  file: File | Blob,
  options: { caption?: string; replyToId?: string; hd?: boolean; voice?: { durationMs: number; waveform: number[] }; name?: string } = {},
) {
  const signal = sendScope.signal;
  await sendPreparedFiles(conversationId, [await prepareFile(file, options)], options, signal);
}

export async function sendFiles(conversationId: string, files: File[], options: { caption?: string; replyToId?: string; hd?: boolean }) {
  const signal = sendScope.signal;
  const failures: unknown[] = [];
  for (let start = 0; start < files.length;) {
    if (signal.aborted) return;
    let end = start + 1;
    const kind = kindOf(files[start]!);
    if (kind === 'image' || kind === 'video') {
      while (end < files.length && end - start < 10 && ['image', 'video'].includes(kindOf(files[end]!))) end++;
    } else if (kind === 'document') {
      while (end < files.length && end - start < 10 && kindOf(files[end]!) === 'document') end++;
    }
    try {
      const prepared = [];
      for (const file of files.slice(start, end)) prepared.push(await prepareFile(file, { hd: options.hd }));
      await sendPreparedFiles(conversationId, prepared, start === 0 ? options : {}, signal);
    } catch (error) {
      failures.push(error);
    }
    start = end;
  }
  if (failures.length) throw failures[0];
}

export async function sendPoll(conversationId: string, poll: PollBody) {
  await sendMessage(conversationId, 'poll', { v: 1, poll });
}

export async function vote(conversationId: string, messageId: string, options: number[], pollRevision: string | null) {
  const me = get().me!.userId;
  const signal = sendScope.signal;
  let previous: ChatMessage['pollVotes'];
  let optimistic: ChatMessage['pollVotes'];
  set((state) => {
    const thread = state.threads[conversationId];
    if (!thread) return {};
    const items = thread.items.map((m) => {
      if (m.id !== messageId) return m;
      previous = m.pollVotes;
      const tallies = new Map((m.pollVotes ?? []).map((t) => [t.option, t.userIds.filter((u) => u !== me)]));
      for (const option of options) tallies.set(option, [...(tallies.get(option) ?? []), me]);
      optimistic = [...tallies.entries()].filter(([, users]) => users.length).map(([option, userIds]) => ({ option, userIds }));
      return { ...m, pollVotes: optimistic };
    });
    return { threads: { ...state.threads, [conversationId]: { ...thread, items } } };
  });
  try {
    await api(`/chat/messages/${messageId}/vote`, { method: 'PUT', body: { options, pollRevision }, signal });
  } catch (error) {
    if (!signal.aborted && optimistic !== undefined) {
      set((state) => {
        const thread = state.threads[conversationId];
        if (!thread) return {};
        const items = thread.items.map((message) => message.id === messageId && message.pollVotes === optimistic
          ? { ...message, pollVotes: previous } : message);
        return { threads: { ...state.threads, [conversationId]: { ...thread, items } } };
      });
    }
    if (!signal.aborted && error instanceof ApiError && error.details?.reason === 'poll_changed') {
      void refreshMessage(conversationId, messageId);
    }
    throw error;
  }
}

export async function editPoll(target: ChatMessage, poll: PollBody) {
  const body: e2ee.MessageBody = { ...target.body, v: 1, poll };
  const { message } = await sealAndPost(target.conversationId, body, (sealed) => api<{ message: WireMessage }>(
    `/chat/messages/${target.id}`, { method: 'PATCH', body: { ...sealed, pollRevision: target.editedAt ?? null } },
  ));
  upsertMessage(target.conversationId, { ...message, body });
}

export async function editText(conversationId: string, messageId: string, text: string, composedPreview?: LinkPreview | null) {
  const previous = get().threads[conversationId]?.items.find((item) => item.id === messageId)?.body;
  const replyMediaId = previous?.replyMediaId;
  const linkPreview = composedPreview === null || new TextEncoder().encode(text).length > 24_000 ? undefined :
    (readLinkPreview(composedPreview, text) ?? readLinkPreview(previous?.linkPreview, text) ?? await createLinkPreview(text));
  const mentions = text.includes('@') ? findMentions(text, groupMentionAliases(get(), conversationId)).slice(0, 256) : undefined;
  const body: e2ee.MessageBody = { v: 1, text, ...(replyMediaId ? { replyMediaId } : {}), ...(linkPreview ? { linkPreview } : {}), ...(mentions ? { mentions } : {}) };
  const { message } = await sealAndPost(conversationId, body, (sealed) => api<{ message: WireMessage }>(`/chat/messages/${messageId}`, { method: 'PATCH', body: sealed }));
  upsertMessage(conversationId, { ...message, body });
}

function applyMessageChange(conversationId: string, messageId: string, deletedAt: string | null) {
  if (messageChanges.get(messageId) === null) return;
  messageChanges.set(messageId, deletedAt);
  const wasLast = get().conversations[conversationId]?.lastMessage?.id === messageId;
  set((state) => {
    const thread = state.threads[conversationId];
    const items = thread?.items.flatMap((message) => message.id === messageId ? (visibleMessage(message) ?? []) : message);
    const summary = state.conversations[conversationId];
    const last = wasLast && summary?.lastMessage
      ? deletedAt === null ? items?.findLast((m) => !m.local) ?? null : visibleMessage({ ...summary.lastMessage, body: summary.lastBody ?? null })
      : null;
    return {
      ...(thread && items ? { threads: { ...state.threads, [conversationId]: { ...thread, items } } } : {}),
      ...(summary && wasLast ? { conversations: { ...state.conversations, [conversationId]: { ...summary, lastMessage: last, lastBody: last?.body ?? null } } } : {}),
      ...(state.pins[conversationId]?.some((pin) => pin.id === messageId) ? {
        pins: { ...state.pins, [conversationId]: state.pins[conversationId]!.filter((pin) => pin.id !== messageId) },
      } : {}),
    };
  });
  if (wasLast && deletedAt === null) void reloadConversation(conversationId);
}

export async function deleteMessage(conversationId: string, messageId: string, scope: 'me' | 'everyone') {
  const generation = startupGeneration;
  const result = await api<{ deletedAt?: string }>(`/chat/messages/${messageId}?scope=${scope}`, { method: 'DELETE' });
  if (generation !== startupGeneration) return;
  if (scope === 'me') applyMessageChange(conversationId, messageId, null);
  else if (result.deletedAt) applyMessageChange(conversationId, messageId, result.deletedAt);
  else await refreshMessage(conversationId, messageId);
}

export async function react(conversationId: string, messageId: string, emoji: string | null) {
  const me = get().me!.userId;
  // Optimistic: show my reaction at once.
  set((state) => {
    const thread = state.threads[conversationId];
    if (!thread) return {};
    const items = thread.items.map((m) => {
      if (m.id !== messageId) return m;
      const reactions = m.reactions.map((r) => ({ ...r, userIds: r.userIds.filter((u) => u !== me) })).filter((r) => r.userIds.length);
      if (emoji) {
        const existing = reactions.find((r) => r.emoji === emoji);
        if (existing) existing.userIds.push(me);
        else reactions.push({ emoji, userIds: [me] });
      }
      return { ...m, reactions };
    });
    return { threads: { ...state.threads, [conversationId]: { ...thread, items } } };
  });
  await api(`/chat/messages/${messageId}/reaction`, { method: 'PUT', body: { emoji } });
}

export async function star(conversationId: string, messageId: string, starred: boolean) {
  await api(`/chat/messages/${messageId}/star`, { method: 'PUT', body: { starred } });
  await refreshMessage(conversationId, messageId);
}

export async function changePins(conversationId: string, ids: string[], pinned: boolean, seconds: PinDuration) {
  if (ids.length === 1) {
    await api(`/chat/messages/${ids[0]}/pin`, { method: 'PUT', body: { pinned, seconds } });
  } else {
    await api(`/chat/conversations/${conversationId}/pins`, { method: 'PUT', body: { messageIds: ids, pinned, seconds } });
  }
  await reloadConversation(conversationId);
}

async function refreshMessage(conversationId: string, messageId: string) {
  try {
    const { message } = await api<{ message: WireMessage }>(`/chat/messages/${messageId}`);
    const [decrypted] = await decrypt([message]);
    upsertMessage(conversationId, decrypted!);
  } catch (error) {
    if (error instanceof ApiError && error.status === 404)
      set((state) => {
        const thread = state.threads[conversationId];
        return thread ? { threads: { ...state.threads, [conversationId]: { ...thread, items: thread.items.filter((m) => m.id !== messageId) } } } : {};
      });
  }
}

/** A single message for reply previews that are not in the loaded page. */
export async function fetchMessage(messageId: string): Promise<ChatMessage | null> {
  try {
    const { message } = await api<{ message: WireMessage }>(`/chat/messages/${messageId}`);
    const [decrypted] = await decrypt([message]);
    return decrypted ? visibleMessage(decrypted) : null;
  } catch {
    return null;
  }
}

// ───────── Conversations: create and manage ─────────

export async function startDirect(userId: string): Promise<string> {
  const { conversation } = await api<{ conversation: ConversationSummary }>('/chat/conversations/direct', { method: 'POST', body: { userId } });
  await storeSummaries([conversation]);
  return conversation.id;
}

export async function createGroup(name: string, memberIds: string[], description = '') {
  const result = await api<{ conversation: ConversationSummary; notAdded: string[] }>('/chat/groups', { method: 'POST', body: { name, description, memberIds } });
  await storeSummaries([result.conversation]);
  return result;
}

export async function updateSettings(conversationId: string, settings: { mutedUntil?: string | null; archived?: boolean; pinned?: boolean; markedUnread?: boolean }) {
  const { conversation } = await api<{ conversation: ConversationSummary }>(`/chat/conversations/${conversationId}/settings`, { method: 'PATCH', body: settings });
  await storeSummaries([conversation]);
}

export const reload = reloadConversation;

/** From the chat list ("Mark as read"): no unread badge, and the others see their messages as read. */
export async function markConversationRead(conversationId: string) {
  const summary = get().conversations[conversationId];
  if (!summary) return;
  const wasMarked = summary.markedUnread;
  set((state) => ({ conversations: { ...state.conversations, [conversationId]: { ...summary, unreadCount: 0, markedUnread: false } } }));
  clearNotifications(conversationId);
  if (wasMarked) await updateSettings(conversationId, { markedUnread: false });
  const last = summary.lastMessage;
  const me = get().me?.userId;
  if (last && !last.id.startsWith('local:') && last.senderId !== me && summary.active) {
    readSent.set(conversationId, last.id);
    await api(`/chat/conversations/${conversationId}/read`, { method: 'POST', body: { messageId: last.id } }).catch(() => readSent.delete(conversationId));
  }
}

export async function setBlocked(userId: string, blocked: boolean) {
  await api(`/users/me/blocks/${userId}`, { method: blocked ? 'PUT' : 'DELETE' });
  await refreshProfile(userId);
}

/** "Exit group": removes me from the group; it stays in my list as read-only history. */
export async function exitGroup(conversationId: string) {
  const me = get().me?.userId;
  if (!me) return;
  await api(`/chat/groups/${conversationId}/members/${me}`, { method: 'DELETE' });
  await reloadConversation(conversationId);
}

// ───────── Live updates ─────────

function watchPresence() {
  const socket = realtime();
  if (!socket?.connected) return;
  const peers = Object.values(get().conversations).map((c) => c.peerId).filter((id): id is string => !!id);
  if (!peers.length) return;
  socket.emit('presence:watch', peers.slice(0, 300), (states: Array<{ userId: string; online: boolean }>) => {
    set((state) => ({ presence: { ...state.presence, ...Object.fromEntries(states.map((s) => [s.userId, { online: s.online }])) } }));
  });
}

let typingTimer: ReturnType<typeof setTimeout> | null = null;
export function setTyping(conversationId: string, active: boolean) {
  realtime()?.emit('typing', { conversationId, active });
  if (typingTimer) clearTimeout(typingTimer);
  if (active) typingTimer = setTimeout(() => realtime()?.emit('typing', { conversationId, active: false }), 4000);
}

function bindRealtime() {
  const socket = connectRealtime();
  const on = (event: string, handler: (payload: any) => void) => {
    socket.on(event, handler);
    cleanup.push(() => socket.off(event, handler));
  };
  cleanup.push(onConnectionState((connection) => set({ connection })));

  socket.on('connect', () => {
    watchPresence();
    // Catch up on anything missed while offline.
    void loadConversations().then(() => {
      const active = get().activeId;
      if (active) return Promise.all([reloadConversation(active), loadNewer(active), loadOlder(active, true)]);
    }).catch(() => {});
  });

  on('chat:message', async ({ conversationId, messageId, senderId, kind, group, muted, mention }: {
    conversationId: string; messageId: string; senderId: string; kind?: string; group?: boolean; muted?: boolean; mention?: MentionAlert;
  }) => {
    const me = get().me?.userId;
    if (!get().conversations[conversationId]) {
      await reloadConversation(conversationId);
    } else if (get().threads[conversationId]?.loaded) {
      await loadNewer(conversationId);
    } else {
      const message = await fetchMessage(messageId);
      if (message && !messageChanges.has(messageId)) {
        const summary = get().conversations[conversationId]!;
        set((state) => ({
          conversations: {
            ...state.conversations,
            [conversationId]: { ...summary, lastMessage: message, lastBody: message.body, unreadCount: senderId === me ? summary.unreadCount : summary.unreadCount + 1, archived: summary.mutedUntil ? summary.archived : false },
          },
        }));
      }
    }
    if (senderId !== me && !messageChanges.has(messageId)) {
      const summary = get().conversations[conversationId];
      if (summary && get().activeId !== conversationId && get().threads[conversationId]?.loaded)
        set((state) => ({ conversations: { ...state.conversations, [conversationId]: { ...summary, unreadCount: summary.unreadCount + 1 } } }));
      acknowledgeDelivery(conversationId);
      markRead(conversationId);
      // The sender stopped typing when the message arrived.
      set((state) => {
        const typing = { ...(state.typing[conversationId] ?? {}) };
        delete typing[senderId];
        return { typing: { ...state.typing, [conversationId]: typing } };
      });
      if (me && get().activeId !== conversationId && kind !== 'system' && kind !== 'call') {
        const summary = get().conversations[conversationId];
        const isMuted = muted ?? (!!summary?.mutedUntil && Date.parse(summary.mutedUntil) > Date.now());
        void loadNotificationPreferences(me).then((pref) => {
          if (get().me?.userId === me && get().activeId !== conversationId &&
            allowMessageAlert(pref, group ?? summary?.kind === 'group', isMuted, mention)) notifyIncoming();
        }, () => {});
      }
    }
  });

  on('chat:message-updated', ({ conversationId, messageId, change, deletedAt }: { conversationId: string; messageId: string; change: string; deletedAt?: string }) => {
    if (change === 'hide' || (change === 'delete' && deletedAt)) {
      applyMessageChange(conversationId, messageId, deletedAt ?? null);
      return;
    }
    if (change === 'expired') {
      applyMessageChange(conversationId, messageId, null);
      return;
    }
    if (get().threads[conversationId]?.items.some((m) => m.id === messageId)) void refreshMessage(conversationId, messageId);
    else if (get().conversations[conversationId]?.lastMessage?.id === messageId || get().pins[conversationId]?.some((pin) => pin.id === messageId)) void reloadConversation(conversationId);
  });

  on('chat:receipt', async ({ conversationId, userId, kind }: { conversationId: string; userId: string; kind?: string }) => {
    if (userId === get().me?.userId) {
      // Read on your phone or another tab: the chat is read here too.
      if (kind === 'read') {
        clearNotifications(conversationId);
        const summary = get().conversations[conversationId];
        if (summary && (summary.unreadCount > 0 || summary.markedUnread))
          set((state) => ({ conversations: { ...state.conversations, [conversationId]: { ...summary, unreadCount: 0, markedUnread: false } } }));
      }
      return;
    }
    const { receipts } = await api<{ receipts: Receipts }>(`/chat/conversations/${conversationId}/receipts`);
    set((state) => ({ receipts: { ...state.receipts, [conversationId]: receipts } }));
  });

  on('chat:conversation', ({ conversationId, change }: { conversationId: string; change?: string }) => {
    deviceCache.delete(conversationId);
    if (change === 'deleted') return forgetConversation(conversationId);
    void reloadConversation(conversationId).then(() => {
      if (get().threads[conversationId]?.loaded) void loadNewer(conversationId);
    });
  });

  on('chat:history-synced', () => { void refreshRestoredHistory().catch(() => {}); });

  on('typing', ({ conversationId, userId, active }: { conversationId: string; userId: string; active: boolean }) => {
    set((state) => {
      const typing = { ...(state.typing[conversationId] ?? {}) };
      if (active) typing[userId] = Date.now() + 6000;
      else delete typing[userId];
      return { typing: { ...state.typing, [conversationId]: typing } };
    });
  });

  on('presence', ({ userId, online, lastSeenAt }: { userId: string; online: boolean; lastSeenAt?: string }) => {
    set((state) => ({
      presence: { ...state.presence, [userId]: { online, lastSeenAt } },
      profiles: lastSeenAt && state.profiles[userId] ? { ...state.profiles, [userId]: { ...state.profiles[userId]!, lastSeenAt } } : state.profiles,
    }));
  });

  on('session:device-revoked', ({ deviceId }: { deviceId: string }) => {
    if (deviceId === get().me?.deviceId) void forgetDeviceKeys().finally(() => window.location.assign('/signin'));
  });

  const onVisible = () => {
    if (document.visibilityState === 'visible' && get().activeId) markRead(get().activeId!);
  };
  document.addEventListener('visibilitychange', onVisible);
  cleanup.push(() => document.removeEventListener('visibilitychange', onVisible));

  // Keep the socket's token fresh alongside the HTTP session refresh.
  const timer = setInterval(async () => {
    if (await refreshSession()) renewRealtimeToken();
  }, 10 * 60_000);
  cleanup.push(() => clearInterval(timer));

  // Remove expired items locally even if a realtime event was missed.
  const typingSweep = setInterval(() => {
    const now = Date.now();
    const typing = get().typing;
    let changed = false;
    const next: typeof typing = {};
    for (const [conversationId, people] of Object.entries(typing)) {
      next[conversationId] = Object.fromEntries(Object.entries(people).filter(([, until]) => until > now));
      if (Object.keys(next[conversationId]!).length !== Object.keys(people).length) changed = true;
    }
    if (changed) set({ typing: next });
    const { activeId, conversations, threads, pins } = get();
    if (activeId) {
      const expired = new Set(threads[activeId]?.items.filter((message) => hasExpired(message.expiresAt, now)).map((message) => message.id));
      const last = conversations[activeId]?.lastMessage;
      if (last && hasExpired(last.expiresAt, now)) expired.add(last.id);
      for (const id of expired) applyMessageChange(activeId, id, null);
    }
    const active = activeId ? pins[activeId] : undefined;
    if (activeId && active?.some((pin) => pinExpired(pin, now))) {
      set((state) => ({ pins: { ...state.pins, [activeId]: (state.pins[activeId] ?? []).filter((pin) => !pinExpired(pin, now)) } }));
    }
  }, 1000);
  cleanup.push(() => clearInterval(typingSweep));
}

// ───────── Notifications ─────────

let audio: AudioContext | null = null;
function notifyIncoming() {
  try {
    audio ??= new AudioContext();
    const osc = audio.createOscillator();
    const gain = audio.createGain();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(880, audio.currentTime);
    osc.frequency.exponentialRampToValueAtTime(1320, audio.currentTime + 0.08);
    gain.gain.setValueAtTime(0.0001, audio.currentTime);
    gain.gain.exponentialRampToValueAtTime(0.08, audio.currentTime + 0.02);
    gain.gain.exponentialRampToValueAtTime(0.0001, audio.currentTime + 0.25);
    osc.connect(gain).connect(audio.destination);
    osc.start();
    osc.stop(audio.currentTime + 0.26);
  } catch {}
  // The push worker owns banners and applies the recipient's preview preferences.
}

// ───────── Lifecycle ─────────

export async function startChat(userId: string) {
  if (started) return;
  started = true;
  const generation = ++startupGeneration;
  try {
    const account = await retryTemporary(() => api<{ deviceId: string }>('/auth/account'));
    if (generation !== startupGeneration) return;
    await ensureDeviceKeys(account.deviceId);
    if (generation !== startupGeneration) return;
    set({ me: { userId, deviceId: account.deviceId } });
    bindRealtime();
    set({ ready: true });
    void loadConversations().catch(() => {});
  } catch (error) {
    if (generation === startupGeneration) started = false;
    throw error;
  }
}

export async function refreshRestoredHistory() {
  const { activeId, threads, me } = get();
  set({ threads: Object.fromEntries(Object.entries(threads).filter(([id, thread]) => id === activeId || !thread.items.some((m) => m.unreadable))) });
  const locked = activeId ? threads[activeId]?.items.filter((m) => m.unreadable) ?? [] : [];
  for (let i = 0; activeId && i < locked.length && get().me === me; i += 8) {
    const messages = await Promise.all(locked.slice(i, i + 8).map((message) => fetchMessage(message.id).catch(() => null)));
    if (get().me !== me) return;
    const byId = new Map(messages.flatMap((message) => message && !message.unreadable ? [[message.id, message] as const] : []));
    set((state) => {
      const current = state.threads[activeId];
      if (!current) return {};
      const items = current.items.map((message) => message.unreadable ? byId.get(message.id) ?? message : message);
      return { threads: { ...state.threads, [activeId]: { ...current, items } } };
    });
  }
  if (get().me === me) await loadConversations();
}

export function stopChat() {
  sendScope.abort();
  sendScope = new AbortController();
  uploadRetries.clear();
  clearAttachmentCache();
  startupGeneration++;
  started = false;
  cleanup.forEach((fn) => fn());
  cleanup = [];
  deviceCache.clear();
  olderPages.clear();
  catchUps.clear();
  readSent.clear();
  deliveredSent.clear();
  messageChanges.clear();
  profileRequests = new Set();
  disconnectRealtime();
  resetChat();
}
