'use client';

import { useMemo, useState } from 'react';
import clsx from 'clsx';
import { AnimatePresence, motion } from 'motion/react';
import { Check, Search, SendHorizontal, Users, Video } from 'lucide-react';
import { Dialog } from '@/components/ui/overlay';
import { Avatar } from '@/components/ui/primitives';
import { EmptyState } from '@/components/ui/empty-state';
import { useI18n } from '@/lib/i18n';
import type { ConversationSummary } from '@talkie/contracts';
import { conversationTitle, orderedConversations, useChat } from '@/lib/chat/store';

/** Pick one or more chats to send something to, as WhatsApp's "Forward to…": search, tap to select, one send button. */
export function ChatPicker({ open, title, preview, limit = 5, onClose, onPick }: {
  open: boolean;
  title: string;
  preview?: string;
  limit?: number;
  onClose: () => void;
  onPick: (conversations: ConversationSummary[]) => void;
}) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const state = useChat();
  const you = bn ? 'আপনি' : 'You';
  const [query, setQuery] = useState('');
  const [chosen, setChosen] = useState<string[]>([]);
  const all = useMemo(() => orderedConversations(state).filter((c) => c.active), [state]);
  const needle = query.trim().toLowerCase();
  const list = needle ? all.filter((c) => conversationTitle(state, c, you).toLowerCase().includes(needle)) : all;
  const close = () => { setQuery(''); setChosen([]); onClose(); };
  const toggle = (id: string) => setChosen((current) => current.includes(id) ? current.filter((x) => x !== id) : current.length < limit ? [...current, id] : current);
  const picked = chosen.map((id) => state.conversations[id]).filter((c): c is ConversationSummary => !!c);

  return (
    <Dialog open={open} onClose={close} title={title}>
      {preview && (
        <div className="mx-5 mb-3 flex items-center gap-3 rounded-2xl border border-border bg-surface-2 p-3">
          <span className="grid size-10 shrink-0 place-items-center rounded-xl bg-brand-soft text-brand"><Video className="size-5" aria-hidden /></span>
          <p className="line-clamp-2 min-w-0 text-sm font-semibold break-all text-muted">{preview}</p>
        </div>
      )}
      <label className="mx-5 mb-2 flex h-11 items-center gap-2 rounded-xl bg-surface-2 px-3 focus-within:ring-2 focus-within:ring-[var(--ring)]">
        <Search className="size-4 shrink-0 text-muted" aria-hidden />
        <input value={query} onChange={(e) => setQuery(e.target.value)} placeholder={bn ? 'খুঁজুন' : 'Search'} aria-label={bn ? 'চ্যাট খুঁজুন' : 'Search chats'} className="min-w-0 flex-1 bg-transparent text-sm outline-none placeholder:text-subtle" />
      </label>
      <div className="scrollbar-thin max-h-[50dvh] min-h-48 overflow-y-auto px-2 pb-2">
        {list.length === 0 ? (
          <EmptyState kind="search" compact title={needle ? (bn ? 'কোনো চ্যাট মেলেনি' : 'No chats found') : (bn ? 'কোনো চ্যাট নেই' : 'No chats yet')} />
        ) : list.map((c) => {
          const on = chosen.includes(c.id);
          const name = conversationTitle(state, c, you);
          const peer = c.peerId ? state.profiles[c.peerId] : undefined;
          return (
            <button key={c.id} type="button" onClick={() => toggle(c.id)} aria-pressed={on}
              className={clsx('flex w-full items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition-colors hover:bg-surface-2', on && 'bg-brand-soft/60')}>
              <span className="relative">
                {c.kind === 'group' && !c.group?.avatarUrl
                  ? <span className="grid size-11 place-items-center rounded-full bg-brand-soft text-brand"><Users className="size-5" aria-hidden /></span>
                  : <Avatar name={name} src={c.group?.avatarUrl ?? peer?.avatarUrl} size={44} />}
                <span className={clsx('absolute -right-0.5 -bottom-0.5 grid size-5 place-items-center rounded-full border-2 border-surface bg-brand text-on-brand transition-transform', on ? 'scale-100' : 'scale-0')}>
                  <Check className="size-3" aria-hidden />
                </span>
              </span>
              <span className="min-w-0 flex-1">
                <span className="block truncate font-bold">{name}</span>
                {c.kind === 'group' && <span className="block text-xs text-subtle">{bn ? 'গ্রুপ' : 'Group'}</span>}
              </span>
            </button>
          );
        })}
      </div>
      <AnimatePresence initial={false}>
        {picked.length > 0 && (
          <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden border-t border-border">
            <div className="flex items-center gap-3 px-5 py-3">
              <p className="line-clamp-2 min-w-0 flex-1 text-sm font-semibold text-muted">{picked.map((c) => conversationTitle(state, c, you)).join(', ')}</p>
              <button type="button" onClick={() => { const targets = picked; close(); onPick(targets); }} aria-label={bn ? 'পাঠান' : 'Send'}
                className="bg-brand-gradient grid size-12 shrink-0 place-items-center rounded-full text-on-brand shadow-[0_8px_24px_-10px_var(--brand)] transition hover:brightness-110">
                <SendHorizontal className="size-5" aria-hidden />
              </button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </Dialog>
  );
}
