'use client';

import { useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import { Star } from 'lucide-react';
import { Dialog } from '@/components/ui/overlay';
import { Avatar, Button } from '@/components/ui/primitives';
import { EmptyState } from '@/components/ui/empty-state';
import { useI18n } from '@/lib/i18n';
import { conversationTitle, nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { chatStrings, listTime } from '@/lib/chat/strings';
import { loadStarred, star } from '@/lib/chat/engine';
import { previewText } from './text';

/** Every message you starred, newest first, with the chat it came from; picking one opens the chat at it. */
export function StarredDialog({ open, onClose }: { open: boolean; onClose: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const s = chatStrings(locale);
  const state = useChat();
  const router = useRouter();
  const [messages, setMessages] = useState<ChatMessage[] | null>(null);
  const [failed, setFailed] = useState(false);

  const load = () => {
    setFailed(false);
    loadStarred().then(setMessages, () => setFailed(true));
  };
  useEffect(() => {
    if (open) load();
  }, [open]);

  const unstar = (message: ChatMessage) => {
    setMessages((list) => list?.filter((m) => m.id !== message.id) ?? null);
    star(message.conversationId, message.id, false).catch(load);
  };

  return (
    <Dialog open={open} onClose={onClose} title={bn ? 'তারকাচিহ্নিত বার্তা' : 'Starred messages'}>
      <div className="scrollbar-thin max-h-[64dvh] min-h-64 overflow-y-auto px-3 pb-4">
        {failed ? (
          <EmptyState kind="search" title={bn ? 'লোড করা যায়নি' : 'Couldn’t load'} action={<Button size="sm" onClick={load}>{bn ? 'আবার চেষ্টা করুন' : 'Try again'}</Button>} />
        ) : messages === null ? (
          <div className="flex h-64 items-center justify-center"><span className="size-8 animate-spin rounded-full border-2 border-brand border-t-transparent" /></div>
        ) : !messages.length ? (
          <EmptyState kind="chat" title={bn ? 'কোনো তারকাচিহ্নিত বার্তা নেই' : 'No starred messages'} />
        ) : (
          <ul className="space-y-1.5">
            {messages.map((message) => {
              const conversation = state.conversations[message.conversationId];
              const who = nameOf(state, message.senderId, s.you);
              const where = conversation ? conversationTitle(state, conversation, s.you) : '';
              return (
                <li key={message.id} className="group flex items-start gap-3 rounded-2xl px-2.5 py-2.5 transition-colors hover:bg-surface-2">
                  <button
                    type="button"
                    onClick={() => {
                      onClose();
                      router.push(`/app?c=${message.conversationId}&m=${message.id}`, { scroll: false });
                    }}
                    className="flex min-w-0 flex-1 items-start gap-3 text-left"
                  >
                    <Avatar name={who} src={state.profiles[message.senderId]?.avatarUrl} size={40} />
                    <span className="min-w-0 flex-1">
                      <span className="flex items-baseline gap-2">
                        <span className="truncate text-sm font-bold">{conversation?.kind === 'group' || who === s.you ? `${who} • ${where}` : who}</span>
                        <span className="ml-auto shrink-0 text-xs text-subtle">{listTime(message.createdAt, locale)}</span>
                      </span>
                      <span className="mt-0.5 line-clamp-3 text-sm text-muted">{previewText(state, message, message.body ?? null, s)}</span>
                    </span>
                  </button>
                  <button type="button" onClick={() => unstar(message)} aria-label={s.unstar} className="inline-flex size-8 shrink-0 items-center justify-center rounded-full text-brand hover:bg-surface-3">
                    <Star className="size-4 fill-current" />
                  </button>
                </li>
              );
            })}
          </ul>
        )}
      </div>
    </Dialog>
  );
}
