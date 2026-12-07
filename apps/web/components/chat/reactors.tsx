'use client';

import { useState } from 'react';
import clsx from 'clsx';
import { Dialog } from '@/components/ui/overlay';
import { Avatar } from '@/components/ui/primitives';
import { useI18n } from '@/lib/i18n';
import { nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { react } from '@/lib/chat/engine';

/** WhatsApp's reaction list: who reacted with what, a tab per emoji; click your own to take it back. */
export function ReactorsDialog({ message, open, onClose }: { message: ChatMessage; open: boolean; onClose: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const state = useChat();
  const me = state.me?.userId;
  const live = state.threads[message.conversationId]?.items.find((m) => m.id === message.id) ?? message;
  const [only, setOnly] = useState<string | null>(null);
  const total = live.reactions.reduce((sum, r) => sum + r.userIds.length, 0);
  const count = (n: number) => n.toLocaleString(bn ? 'bn-BD' : 'en');
  const rows = live.reactions
    .filter((r) => !only || r.emoji === only)
    .flatMap((r) => r.userIds.map((userId) => ({ emoji: r.emoji, userId })))
    .sort((a, b) => (a.userId === me ? -1 : b.userId === me ? 1 : 0));
  const chip = (emoji: string | null, label: string) => (
    <button key={emoji ?? 'all'} type="button" onClick={() => setOnly(emoji)} aria-pressed={only === emoji}
      className={clsx('h-9 shrink-0 rounded-full border px-3.5 text-sm font-bold transition-colors', only === emoji ? 'border-brand/50 bg-brand-soft text-brand' : 'border-transparent bg-surface-2 text-text hover:bg-surface-3')}>
      {label}
    </button>
  );
  return (
    <Dialog open={open && total > 0} onClose={onClose} title={bn ? `${count(total)}টি রিঅ্যাকশন` : total === 1 ? '1 reaction' : `${total} reactions`}>
      <div className="scrollbar-thin flex gap-2 overflow-x-auto px-5 pb-3">
        {chip(null, `${bn ? 'সব' : 'All'} ${count(total)}`)}
        {live.reactions.map((r) => chip(r.emoji, `${r.emoji} ${count(r.userIds.length)}`))}
      </div>
      <ul className="scrollbar-thin max-h-[50dvh] overflow-y-auto px-2 pb-4">
        {rows.map(({ emoji, userId }) => {
          const mine = userId === me;
          const name = mine ? (bn ? 'আপনি' : 'You') : nameOf(state, userId, 'You');
          const body = (
            <>
              <Avatar name={name} src={state.profiles[userId]?.avatarUrl} size={40} />
              <span className="min-w-0 flex-1">
                <span className="block truncate font-bold">{name}</span>
                {mine && <span className="block text-xs text-subtle">{bn ? 'সরাতে ক্লিক করুন' : 'Click to remove'}</span>}
              </span>
              <span className="text-2xl">{emoji}</span>
            </>
          );
          return (
            <li key={`${emoji}-${userId}`}>
              {mine
                ? <button type="button" onClick={() => void react(live.conversationId, live.id, null)} className="flex w-full items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition-colors hover:bg-surface-2">{body}</button>
                : <div className="flex items-center gap-3 px-3 py-2.5">{body}</div>}
            </li>
          );
        })}
      </ul>
    </Dialog>
  );
}
