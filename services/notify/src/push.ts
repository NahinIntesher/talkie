import type { Logger } from '@talkie/core';
import type { Database } from '@talkie/db';
import type { BusEvent } from '@talkie/bus';
import { CALL_RING_MS, allowMessageAlert, type MentionAlert, type MutedGroupMentions } from '@talkie/contracts';
import type { Fcm, PushMessage } from './fcm.ts';

type Locale = 'bn' | 'en';
interface Profile {
  id: string;
  displayName: string;
  locale: Locale;
}

/** Message previews stay end-to-end encrypted: a notification says who wrote and what kind of message, never the text. */
const words: Record<Locale, Record<string, string> & { text: string; hidden: string; videoCall: string; voiceCall: string; groupCall: string }> = {
  en: {
    text: 'New message',
    mentioned: 'mentioned you',
    everyone: 'mentioned everyone',
    image: '📷 Photo',
    video: '🎥 Video',
    voice: '🎤 Voice message',
    audio: '🎵 Audio',
    document: '📄 Document',
    poll: '📊 Poll',
    sticker: 'Sticker',
    location: '📍 Location',
    contact: '👤 Contact',
    hidden: 'New message',
    videoCall: 'Incoming video call',
    voiceCall: 'Incoming voice call',
    groupCall: 'Group call',
  },
  bn: {
    text: 'নতুন মেসেজ',
    mentioned: 'আপনাকে মেনশন করেছেন',
    everyone: 'সবাইকে মেনশন করেছেন',
    image: '📷 ছবি',
    video: '🎥 ভিডিও',
    voice: '🎤 ভয়েস মেসেজ',
    audio: '🎵 অডিও',
    document: '📄 ডকুমেন্ট',
    poll: '📊 পোল',
    sticker: 'স্টিকার',
    location: '📍 লোকেশন',
    contact: '👤 কন্টাক্ট',
    hidden: 'নতুন মেসেজ',
    videoCall: 'ভিডিও কল আসছে',
    voiceCall: 'ভয়েস কল আসছে',
    groupCall: 'গ্রুপ কল',
  },
};

interface Deps {
  /** https://talkie.kodofact.com, where web notifications lead. */
  origin: string;
  db: Database;
  fcm: Fcm;
  log: Logger;
  profiles: (ids: string[]) => Promise<Profile[]>;
  avatar: (senderId: string, recipients: string[]) => Promise<{ avatarUrl: string | null; recipients: string[] }>;
}

interface Preference {
  user_id: string;
  messages: number;
  groups_enabled: number;
  calls: number;
  show_preview: number;
  muted_group_mentions?: MutedGroupMentions;
}

export function pushHandlers({ origin, db, fcm, log, profiles, avatar }: Deps) {
  const placeholders = (list: unknown[]) => list.map(() => '?').join(',');

  const preferences = async (userIds: string[]) => {
    const rows = await db.query<Preference>(`SELECT * FROM notification_preferences WHERE user_id IN (${placeholders(userIds)})`, userIds);
    const byUser = new Map(rows.map((row) => [row.user_id, row]));
    // No row: everything on (the defaults).
    return (id: string) => byUser.get(id) ?? { user_id: id, messages: 1, groups_enabled: 1, calls: 1, show_preview: 1 };
  };

  /** Sends to every device of each user; forgets tokens Firebase says are dead. */
  const deliver = async (userIds: string[], build: (userId: string, deviceId: string) => PushMessage | null) => {
    if (!userIds.length) return;
    const tokens = await db.query<{ device_id: string; user_id: string; token: string; inline_reply: number; phone_ringtone: number; full_screen_calls: number }>(
      `SELECT device_id, user_id, token, inline_reply, phone_ringtone, full_screen_calls FROM push_tokens WHERE provider = 'fcm' AND user_id IN (${placeholders(userIds)})`,
      userIds,
    );
    await Promise.all(
      tokens.map(async (row) => {
        const message = build(row.user_id, row.device_id);
        if (!message) return;
        // Only the Android app understands the silent "stop ringing" message.
        if (message.data.type === 'call-ended' && !row.full_screen_calls) return;
        // Only the Android app understands the silent "you read this chat" message.
        if (message.data.type === 'read' && !row.inline_reply) return;
        if (message.channel === 'calls' && row.phone_ringtone) message.channel = 'incoming_calls';
        message.data = { ...message.data, deviceId: row.device_id, userId: row.user_id };
        const useLocalNotification = message.data.type === 'call-ended' || message.data.type === 'read' || (message.data.type === 'message' && !!row.inline_reply) ||
          (message.data.type === 'call' && !!row.full_screen_calls);
        const result = await fcm.send(row.token, message, useLocalNotification);
        if (result === 'invalid_token') await db.run('DELETE FROM push_tokens WHERE device_id = ? AND token = ?', [row.device_id, row.token]);
      }),
    );
  };

  const stopRinging = (callId: string): PushMessage => ({
    title: 'Talkie', body: '', data: { type: 'call-ended', callId }, channel: 'calls', tag: callId, urgent: true, ttlSeconds: 60,
  });

  return {
    async messageSent(event: BusEvent) {
      const p = event.payload as {
        recipients: string[];
        conversationId: string;
        messageId: string;
        senderId: string;
        kind: string;
        mutedBy?: string[];
        groupName?: string | null;
        mentionIds?: string[];
        sealed?: { ciphertext: string; nonce: string; senderDeviceId: string; senderIdentityKey: string; keys: Record<string, string> };
      };
      if (p.kind === 'system' || p.kind === 'call') return;
      const muted = new Set(p.mutedBy ?? []);
      const group = p.groupName ?? null;
      const mentions = new Set(group ? p.mentionIds ?? [] : []);
      const targets = p.recipients.filter((id) => id !== p.senderId && (!muted.has(id) || mentions.has(id) || mentions.has('all')));
      if (!targets.length) return;
      const [people, prefer, photo] = await Promise.all([
        profiles([p.senderId, ...targets]), preferences(targets),
        avatar(p.senderId, targets).catch(() => null),
      ]);
      const photoRecipients = new Set(photo?.recipients);
      const byId = new Map(people.map((person) => [person.id, person]));
      const sender = byId.get(p.senderId)?.displayName ?? 'Talkie';
      await deliver(targets, (userId, deviceId) => {
        const pref = prefer(userId);
        const mention: MentionAlert | undefined = mentions.has(userId) ? 'personal' : mentions.has('all') ? 'everyone' : undefined;
        if (!allowMessageAlert({ messages: !!pref.messages, groups: !!pref.groups_enabled, mutedGroupMentions: pref.muted_group_mentions }, !!group, muted.has(userId), mention)) return null;
        // Still encrypted: only this phone's own key opens it, to put the real text in the notification.
        const sealedKey = pref.show_preview ? p.sealed?.keys[deviceId] : undefined;
        const envelope: Record<string, string> = sealedKey && p.sealed
          ? { c: p.sealed.ciphertext, n: p.sealed.nonce, k: sealedKey, sd: p.sealed.senderDeviceId, si: p.sealed.senderIdentityKey }
          : {};
        const w = words[byId.get(userId)?.locale ?? 'bn'];
        const what = w[p.kind] ?? w.text;
        const preview = !!pref.show_preview;
        return {
          title: preview ? (group ?? sender) : 'Talkie',
          body: preview ? (mention ? `${sender} ${w[mention === 'personal' ? 'mentioned' : 'everyone']}` : group ? `${sender}: ${what}` : what) : w.hidden,
          data: {
            type: 'message', conversationId: p.conversationId, messageId: p.messageId, locale: byId.get(userId)?.locale ?? 'bn',
            ...envelope, ...(preview ? { sn: sender, ...(group ? { g: '1' } : {}) } : {}),
            ...(preview && photo?.avatarUrl && photoRecipients.has(userId) ? { avatarUrl: photo.avatarUrl, senderName: sender } : {}),
          },
          channel: 'messages',
          tag: p.conversationId,
          link: `${origin}/app?c=${p.conversationId}`,
        };
      });
    },

    async callRinging(event: BusEvent) {
      const p = event.payload as { recipients: string[]; callId: string; conversationId: string; initiatorId: string; media: 'audio' | 'video'; group?: boolean };
      const targets = p.recipients.filter((id) => id !== p.initiatorId);
      if (!targets.length) return;
      const expiresAt = Date.parse(event.occurredAt) + CALL_RING_MS;
      if (!Number.isFinite(expiresAt) || expiresAt <= Date.now()) return;
      const [people, prefer, photo] = await Promise.all([
        profiles([p.initiatorId, ...targets]), preferences(targets),
        avatar(p.initiatorId, targets).catch(() => null),
      ]);
      const photoRecipients = new Set(photo?.recipients);
      const byId = new Map(people.map((person) => [person.id, person]));
      const caller = byId.get(p.initiatorId)?.displayName ?? 'Talkie';
      await deliver(targets, (userId) => {
        const pref = prefer(userId);
        const ttlSeconds = Math.ceil((expiresAt - Date.now()) / 1000);
        if (!pref.calls || ttlSeconds <= 0) return null;
        const w = words[byId.get(userId)?.locale ?? 'bn'];
        // The caller's photo for the call screen and notification, when they share it with this person.
        const face: Record<string, string> = pref.show_preview && photo?.avatarUrl && photoRecipients.has(userId) ? { avatarUrl: photo.avatarUrl } : {};
        return {
          title: pref.show_preview ? caller : 'Talkie',
          body: `${p.media === 'video' ? w.videoCall : w.voiceCall}${p.group ? ` · ${w.groupCall}` : ''}`,
          data: { type: 'call', callId: p.callId, conversationId: p.conversationId, media: p.media, expiresAt: String(expiresAt), locale: byId.get(userId)?.locale ?? 'bn', ...face },
          channel: 'calls',
          tag: p.callId, // same tag as the web app's own call notification, so the browser shows one
          urgent: true,
          link: `${origin}/app`,
          // A ring is useless a minute later.
          ttlSeconds,
        };
      });
    },

    /** Someone answered or declined on one device: their other phones stop ringing at once. */
    async callUpdated(event: BusEvent) {
      const p = event.payload as { callId: string; change: string; userId?: string };
      if (!p.userId || (p.change !== 'joined' && p.change !== 'declined')) return;
      await deliver([p.userId], () => stopRinging(p.callId));
    },

    async callEnded(event: BusEvent) {
      const p = event.payload as { recipients?: string[]; missedIds?: string[]; joinedIds?: string[]; initiatorId: string; conversationId: string; callId: string; media: 'audio' | 'video' };
      // Phones that may still be ringing for a call that was answered elsewhere or declined.
      const others = [...new Set([...(p.recipients ?? []), ...(p.missedIds ?? [])])].filter((id) => id !== p.initiatorId);
      if (others.length) await deliver(others, () => stopRinging(p.callId));
      const targets = p.missedIds ?? [];
      if (!targets.length) return;
      const [people, prefer] = await Promise.all([profiles([p.initiatorId, ...targets]), preferences(targets)]);
      const byId = new Map(people.map((person) => [person.id, person]));
      const caller = byId.get(p.initiatorId)?.displayName ?? 'Talkie';
      await deliver(targets, (id) => {
        const pref = prefer(id);
        if (!pref.calls) return null;
        const en = byId.get(id)?.locale === 'en';
        return {
          title: pref.show_preview ? caller : 'Talkie',
          body: en ? (p.media === 'video' ? 'Missed video call' : 'Missed voice call') : (p.media === 'video' ? 'মিসড ভিডিও কল' : 'মিসড ভয়েস কল'),
          data: { type: 'missed-call', callId: p.callId, conversationId: p.conversationId },
          channel: 'messages',
          tag: p.callId,
          link: `${origin}/app?c=${p.conversationId}`,
        };
      });
    },

    /** You read a chat (on any device): every phone of yours clears its notification for it, as in WhatsApp. */
    async conversationRead(event: BusEvent) {
      const p = event.payload as { conversationId: string; userId?: string; kind?: string; messageId?: string };
      if (p.kind !== 'read' || !p.userId) return;
      // A late replay (a new consumer reading old events) has nothing left to clear.
      if (Date.now() - Date.parse(event.occurredAt) > 30 * 60_000) return;
      await deliver([p.userId], () => ({
        title: 'Talkie', body: '', data: { type: 'read', conversationId: p.conversationId, ...(p.messageId ? { messageId: p.messageId } : {}) },
        channel: 'messages', tag: p.conversationId, ttlSeconds: 6 * 3600,
      }));
    },

    async deviceRevoked(event: BusEvent) {
      const { deviceId } = event.payload as { deviceId: string };
      await db.run('DELETE FROM push_tokens WHERE device_id = ?', [deviceId]);
      log.debug({ deviceId }, 'push token removed for signed-out device');
    },
  };
}
