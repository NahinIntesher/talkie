import type { MutedGroupMentions } from '@talkie/contracts';
import { api } from './api';

export interface NotificationPreferences {
  messages: boolean;
  groups: boolean;
  calls: boolean;
  showPreview: boolean;
  mutedGroupMentions: MutedGroupMentions;
}

export const notificationDefaults: NotificationPreferences = {
  messages: true, groups: true, calls: true, showPreview: true, mutedGroupMentions: 'personal',
};

let cached: { userId: string; until: number; value: Promise<NotificationPreferences> } | undefined;

export function loadNotificationPreferences(userId: string, refresh = false, signal?: AbortSignal) {
  if (!refresh && cached?.userId === userId && cached.until > Date.now()) return cached.value;
  const value = api<Partial<NotificationPreferences>>('/notify/preferences', { signal })
    .then((prefs) => ({ ...notificationDefaults, ...prefs }));
  cached = { userId, until: Date.now() + 45_000, value };
  void value.catch(() => { if (cached?.value === value) cached = undefined; });
  return value;
}

export async function saveNotificationPreferences(userId: string, value: NotificationPreferences) {
  await api('/notify/preferences', { method: 'PUT', body: value });
  cached = { userId, until: Date.now() + 45_000, value: Promise.resolve(value) };
}
