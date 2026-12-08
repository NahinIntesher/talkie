/** Unsent text per chat, kept while the tab is open and dropped on sign-out. */
export const drafts = new Map<string, string>();

/** The unsent text of a chat, if any. */
export function draftOf(conversationId: string): string | undefined {
  const value = drafts.get(conversationId);
  return value?.trim() ? value : undefined;
}

export const clearDrafts = () => drafts.clear();
