import { mentionAliases } from '@talkie/contracts';
import type { ChatState } from './store';

export function groupMentionAliases(state: ChatState, conversationId: string) {
  if (state.conversations[conversationId]?.kind !== 'group') return new Map<string, string | null>();
  return mentionAliases((state.members[conversationId] ?? []).flatMap((member) => {
    const profile = state.profiles[member.userId];
    return profile ? [profile] : [];
  }));
}
