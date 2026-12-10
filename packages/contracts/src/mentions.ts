export interface Mention {
  start: number;
  end: number;
  userId: string;
}

export interface MentionMember {
  id: string;
  username?: string;
  displayName?: string;
  nickname?: string | null;
}

export function mentionAliases(people: readonly MentionMember[]) {
  const aliases = new Map<string, string | null>([['all', 'all']]);
  const nameOf = (name?: string | null) => name?.trim().toLowerCase();
  for (const person of people) {
    for (const value of [person.nickname, person.displayName]) {
      const alias = nameOf(value);
      if (alias && alias !== 'all') aliases.set(alias, !aliases.has(alias) || aliases.get(alias) === person.id ? person.id : null);
    }
  }
  for (const person of people) {
    const alias = nameOf(person.username);
    if (alias && alias !== 'all') aliases.set(alias, person.id);
  }
  return aliases;
}

export function mentionLabel(person: MentionMember, aliases: ReadonlyMap<string, string | null>) {
  const name = person.nickname?.trim() || person.displayName?.trim();
  if (name && aliases.get(name.toLowerCase()) === person.id) return name;
  const username = person.username?.trim();
  return username && aliases.get(username.toLowerCase()) === person.id ? username : '';
}

const escape = (value: string) => value.replace(/[.*+?^\u0024{}()|[\]\\]/g, '\\$&');

export function findMentions(text: string, aliases: ReadonlyMap<string, string | null>): Mention[] {
  if (!text.includes('@')) return [];
  const names = [...aliases.keys()].sort((a, b) => b.length - a.length);
  if (!names.length) return [];
  const word = '[\\p{L}\\p{M}\\p{N}_@\\u200c\\u200d]';
  const pattern = new RegExp('https?://[^\\s]+|(?<!' + word + ')@(' + names.map(escape).join('|') + ')(?!' + word + ')', 'giu');
  const mentions: Mention[] = [];
  for (const match of text.matchAll(pattern)) {
    const userId = match[1] ? aliases.get(match[1].toLowerCase()) : null;
    if (userId) mentions.push({ start: match.index, end: match.index + match[0].length, userId });
  }
  return mentions;
}

export function readMentions(text: string, value: unknown): Mention[] | undefined {
  if (!Array.isArray(value)) return;
  const mentions: Mention[] = [];
  let previous = 0;
  for (const item of value.slice(0, 256)) {
    if (!item || !Number.isSafeInteger(item.start) || !Number.isSafeInteger(item.end) || typeof item.userId !== 'string' ||
        !/^(?:all|[1-9]\d{0,19})$/.test(item.userId) || item.start < previous || item.end <= item.start + 1 ||
        item.end > text.length || text[item.start] !== '@') continue;
    mentions.push({ start: item.start, end: item.end, userId: item.userId });
    previous = item.end;
  }
  return mentions;
}

export type MutedGroupMentions = 'personal' | 'everyone' | 'off';
export type MentionAlert = 'personal' | 'everyone';

export const allowMessageAlert = (preferences: { messages: boolean; groups: boolean; mutedGroupMentions?: MutedGroupMentions },
  group: boolean, muted: boolean, mention?: MentionAlert) => {
  if (!group) return !muted && preferences.messages;
  if (!muted) return preferences.groups;
  const mode = preferences.mutedGroupMentions ?? 'personal';
  return preferences.groups && mode !== 'off' && (mention === 'personal' || (mode === 'everyone' && mention === 'everyone'));
};
