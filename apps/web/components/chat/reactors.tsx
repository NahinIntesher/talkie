'use client';

import { useEffect, useState } from 'react';
import clsx from 'clsx';
import { Dialog } from '@/components/ui/overlay';
import { Avatar } from '@/components/ui/primitives';
import { useI18n } from '@/lib/i18n';
import { useChat, type ChatMessage } from '@/lib/chat/store';
import { loadProfiles } from '@/lib/chat/engine';

export function ReactorsDialog({ message, onClose, onRemove }: { message: ChatMessage; onClose: () => void; onRemove: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const state = useChat();
  const me = state.me?.userId;
  const live = state.threads[message.conversationId]?.items.find((m) => m.id === message.id) ?? message;
  const reactions = live.reactions;
  const [only, setOnly] = useState<string | null>(null);
  const filter = reactions.some((r) => r.emoji === only) ? only : null;
  const total = reactions.reduce((sum, r) => sum + r.userIds.length, 0);
  const count = (n: number) => n.toLocaleString(bn ? 'bn-BD' : 'en');
  const rows = reactions
    .filter((r) => !filter || r.emoji === filter)
    .flatMap((r) => r.userIds.map((userId) => ({ emoji: r.emoji, userId })))
    .sort((a, b) => Number(b.userId === me) - Number(a.userId === me));
  useEffect(() => {
    void loadProfiles(reactions.flatMap((r) => r.userIds).filter((id) => id !== me));
  }, [me, reactions]);

  const chip = (emoji: string | null, label: string) => (
    <button key={emoji ?? 'all'} type="button" onClick={() => setOnly(emoji)} aria-pressed={filter === emoji}
      className={clsx('h-9 shrink-0 rounded-full border px-3.5 text-sm font-medium transition-colors', filter === emoji ? 'border-brand/50 bg-brand-soft text-brand' : 'border-transparent bg-surface-2 text-text hover:bg-surface-3')}>
      {label}
    </button>
  );
  return (
    <Dialog open onClose={onClose} title={bn ? `${count(total)}টি রিঅ্যাকশন` : total === 1 ? '1 reaction' : `${count(total)} reactions`}>
      {total === 0 ? <p className="px-5 pb-6 text-sm text-muted">{bn ? 'এখনো কোনো রিঅ্যাকশন নেই' : 'No reactions yet'}</p> : <>
      <div className="scrollbar-thin flex gap-2 overflow-x-auto px-5 pb-3">
        {chip(null, `${bn ? 'সব' : 'All'} ${count(total)}`)}
        {reactions.map((r) => chip(r.emoji, `${r.emoji} ${count(r.userIds.length)}`))}
      </div>
      <ul className="scrollbar-thin max-h-[50dvh] overflow-y-auto px-2 pb-4">
        {rows.map(({ emoji, userId }) => {
          const mine = userId === me;
          const profile = state.profiles[userId];
          const name = mine
            ? (bn ? 'আপনি' : 'You')
            : profile?.nickname || profile?.displayName || (profile?.username ? `@${profile.username}` : bn ? 'অজানা ব্যবহারকারী' : 'Unknown user');
          const body = (
            <>
              <Avatar name={name} src={profile?.avatarUrl} size={40} />
              <span className="min-w-0 flex-1">
                <span className="block truncate font-normal">{name}</span>
                {mine && <span className="block text-xs text-subtle">{bn ? 'সরাতে ক্লিক করুন' : 'Click to remove'}</span>}
              </span>
              <span className="text-2xl">{emoji}</span>
            </>
          );
          return (
            <li key={`${emoji}-${userId}`}>
              {mine
                ? <button type="button" onClick={onRemove} className="flex w-full items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition-colors hover:bg-surface-2">{body}</button>
                : <div className="flex items-center gap-3 px-3 py-2.5">{body}</div>}
            </li>
          );
        })}
      </ul>
      </>}
    </Dialog>
  );
}
