'use client';

import { memo, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { Archive, BellOff, Check, ChevronDown, Clock, EllipsisVertical, MessageCirclePlus, Pin, Search, Star, Users, X } from 'lucide-react';
import { Avatar, IconButton } from '@/components/ui/primitives';
import { Menu } from '@/components/ui/overlay';
import { EmptyState } from '@/components/ui/empty-state';
import { FloatingMenu, useChatActions, type ActionItem } from './chat-actions';
import { useI18n } from '@/lib/i18n';
import { conversationTitle, nameOf, orderedConversations, useChat, type ChatState } from '@/lib/chat/store';
import { chatStrings, listTime } from '@/lib/chat/strings';
import { previewText } from './text';
import { draftOf } from '@/lib/chat/drafts';
import { StarredDialog } from './starred-dialog';
import { useStatus } from '@/lib/chat/status';
import { useRouter } from 'next/navigation';
import { CHAT_SEARCH_ID } from '@/components/ui/shortcuts';
import { loadConversations } from '@/lib/chat/engine';
import { realtime } from '@/lib/realtime';

type Filter = 'all' | 'unread' | 'groups' | 'archived';

export function ConversationList({
  activeId,
  onOpen,
  onNewChat,
  onInfo,
}: {
  activeId: string | null;
  onOpen: (id: string) => void;
  onNewChat: (query?: string) => void;
  onInfo?: (id: string) => void;
}) {
  const { locale, t } = useI18n();
  const s = chatStrings(locale);
  const state = useChat();
  const [filter, setFilter] = useState<Filter>('all');
  const [query, setQuery] = useState('');
  // WhatsApp-style selection (long-press on touch, or "Select chats" in the menu).
  const [selected, setSelected] = useState<string[]>([]);
  const [menu, setMenu] = useState<{ id: string; x: number; y: number } | null>(null);
  const selecting = selected.length > 0;
  const clearSelection = useCallback(() => setSelected([]), []);

  const list = useMemo(() => {
    const q = query.trim().toLowerCase().replace(/^@/, '');
    return orderedConversations(state).filter((c) => {
      if (filter === 'archived' ? !c.archived : c.archived && !q) return false;
      if (filter === 'unread' && !(c.unreadCount > 0 || c.markedUnread)) return false;
      if (filter === 'groups' && c.kind !== 'group') return false;
      if (!q) return true;
      const peer = c.peerId ? state.profiles[c.peerId] : undefined;
      return conversationTitle(state, c, s.you).toLowerCase().includes(q) || peer?.username.includes(q);
    });
  }, [state, filter, query, s.you]);

  const archivedCount = Object.values(state.conversations).filter((c) => c.archived).length;
  const visibleIds = useMemo(() => list.map((c) => c.id), [list]);
  const toggle = useCallback((id: string) => setSelected((current) => (current.includes(id) ? current.filter((x) => x !== id) : [...current, id])), []);
  const actions = useChatActions({
    onSelectMode: (id) => setSelected((current) => (id === '*' ? visibleIds : current.includes(id) ? current : [...current, id])),
    onInfo: onInfo ? (id) => (onOpen(id), onInfo(id)) : undefined,
    onDone: clearSelection,
  });
  const openMenu = useCallback((id: string, x: number, y: number) => setMenu({ id, x, y }), []);

  // Chats that left the list leave the selection; Escape ends it.
  useEffect(() => {
    setSelected((current) => {
      const next = current.filter((id) => state.conversations[id]);
      return next.length === current.length ? current : next;
    });
  }, [state.conversations]);
  useEffect(() => {
    if (!selecting) return;
    const onKey = (event: KeyboardEvent) => event.key === 'Escape' && clearSelection();
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [selecting, clearSelection]);

  const [starred, setStarred] = useState(false);
  const looksLikeUsername = /^@?[a-z0-9._]{3,32}$/i.test(query.trim());

  return (
    <section className="flex h-full w-full flex-col bg-surface" aria-label={t.app.chats}>
      {selecting ? (
        <SelectionBar count={selected.length} items={actions.items(selected, { all: visibleIds })} onCancel={clearSelection} moreLabel={actions.moreLabel} cancelLabel={s.cancel} />
      ) : (
        <div className="flex h-[4.25rem] items-center justify-between px-5 pt-2">
          <h1 className="text-[1.8rem] font-bold tracking-[-0.04em]"><span className="talkie-home-wordmark">Talkie</span><span className="sr-only"> · {t.app.chats}</span></h1>
          <div className="flex items-center gap-1">
            <ConnectionBadge />
            <IconButton label={locale === 'bn' ? 'তারকাচিহ্নিত বার্তা' : 'Starred messages'} onClick={() => setStarred(true)}>
              <Star className="size-5" />
            </IconButton>
            <IconButton label={s.newChat} onClick={() => onNewChat()}>
              <MessageCirclePlus className="size-5" />
            </IconButton>
          </div>
        </div>
      )}

      <div className="px-4 pt-2">
        <label className="flex h-11 items-center gap-2.5 rounded-2xl bg-surface-2 px-4 transition focus-within:bg-surface focus-within:ring-1 focus-within:ring-[var(--ring-field)]">
          <Search className="size-[1.1rem] text-subtle" aria-hidden />
          <span className="sr-only">{s.searchChats}</span>
          <input
            value={query}
            onChange={(event) => setQuery(event.target.value)}
            id={CHAT_SEARCH_ID}
            placeholder={t.app.search}
            autoCapitalize="none"
            spellCheck={false}
            className="h-full min-w-0 flex-1 bg-transparent text-[0.95rem] outline-none placeholder:text-subtle"
          />
          {query && (
            <button onClick={() => setQuery('')} aria-label={s.cancel} className="text-subtle hover:text-text">
              <X className="size-4" />
            </button>
          )}
        </label>
      </div>

      <div className="scrollbar-thin flex gap-2 overflow-x-auto px-4 py-3" role="tablist" aria-label={s.searchChats}>
        {(['all', 'unread', 'groups', ...(archivedCount ? (['archived'] as const) : [])] as Filter[]).map((value) => (
          <button
            key={value}
            role="tab"
            aria-selected={filter === value}
            onClick={() => setFilter(value)}
            className={clsx(
              'h-8 shrink-0 rounded-full px-3.5 text-sm font-medium transition-colors',
              filter === value ? 'bg-text text-bg' : 'bg-surface-2 text-muted hover:text-text',
            )}
          >
            {value === 'archived' ? `${s.archived} · ${archivedCount}` : s[value]}
          </button>
        ))}
      </div>

      <div className="scrollbar-thin flex-1 overflow-y-auto px-2 pb-4" role="list">
        {query && looksLikeUsername && (
          <button onClick={() => onNewChat(query.trim().replace(/^@/, ''))} className="mx-1 mb-1 flex w-[calc(100%-0.5rem)] items-center gap-3 rounded-2xl px-3 py-3 text-left transition-colors hover:bg-surface-2">
            <span className="inline-flex size-12 items-center justify-center rounded-full bg-brand-soft text-brand">
              <Search className="size-5" aria-hidden />
            </span>
            <span className="font-semibold text-brand">{s.findByUsername.replace('{u}', query.trim().replace(/^@/, '').toLowerCase())}</span>
          </button>
        )}
        <AnimatePresence initial={false}>
          {list.map((conversation) => (
            <motion.div key={conversation.id} layout="position" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.18 }}>
              <Row
                id={conversation.id}
                active={conversation.id === activeId}
                selecting={selecting}
                selected={selected.includes(conversation.id)}
                onOpen={onOpen}
                onToggle={toggle}
                onMenu={openMenu}
              />
            </motion.div>
          ))}
        </AnimatePresence>
        {state.ready && !list.length && (
          <EmptyState
            kind={query ? 'search' : 'chat'}
            title={query ? s.noResults : t.app.emptyChatsTitle}
            action={!query && (
              <button onClick={() => onNewChat()} className="bg-brand-gradient rounded-2xl px-5 py-2.5 text-sm font-semibold text-on-brand shadow-card">
                {s.startChat}
              </button>
            )}
          />
        )}
        {!state.ready && <ListSkeleton />}
      </div>
      <StarredDialog open={starred} onClose={() => setStarred(false)} />
      <FloatingMenu at={menu} items={menu ? actions.items([menu.id], { all: visibleIds }).filter((item) => item.key !== 'all') : []} onClose={() => setMenu(null)} label={actions.moreLabel} />
      {actions.dialogs}
    </section>
  );
}

/** The header while chats are selected: how many, the main actions, the rest in a menu. */
function SelectionBar({ count, items, onCancel, moreLabel, cancelLabel }: { count: number; items: ActionItem[]; onCancel: () => void; moreLabel: string; cancelLabel: string }) {
  const main = items.filter((item) => ['pin', 'mute', 'archive'].includes(item.key));
  const rest = items.filter((item) => !['pin', 'mute', 'archive'].includes(item.key));
  return (
    <motion.div initial={{ opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} className="flex h-[4.25rem] items-center gap-1 px-3 pt-2">
      <IconButton label={cancelLabel} onClick={onCancel}>
        <X className="size-5" />
      </IconButton>
      <AnimatePresence mode="popLayout" initial={false}>
        <motion.span key={count} initial={{ scale: 0.7, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} exit={{ scale: 0.7, opacity: 0 }} className="ml-1 flex-1 text-xl font-extrabold tabular-nums">
          {count}
        </motion.span>
      </AnimatePresence>
      {main.map((item) => (
        <IconButton key={item.key} label={item.label} title={item.label} onClick={item.onSelect}>
          <span className="[&>svg]:size-5">{item.icon}</span>
        </IconButton>
      ))}
      <Menu
        label={moreLabel}
        items={rest.map((item) => ({ label: item.label, icon: item.icon, danger: item.danger, onSelect: item.onSelect }))}
        trigger={(props) => (
          <IconButton label={moreLabel} {...props}>
            <EllipsisVertical className="size-5" />
          </IconButton>
        )}
      />
    </motion.div>
  );
}

const Row = memo(function Row({
  id,
  active,
  selecting,
  selected,
  onOpen,
  onToggle,
  onMenu,
}: {
  id: string;
  active: boolean;
  selecting: boolean;
  selected: boolean;
  onOpen: (id: string) => void;
  onToggle: (id: string) => void;
  onMenu: (id: string, x: number, y: number) => void;
}) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const state = useChat();
  const press = useRef<{ timer: ReturnType<typeof setTimeout>; fired: boolean } | null>(null);
  const conversation = state.conversations[id];
  if (!conversation) return null;
  const title = conversationTitle(state, conversation, s.you);
  const peer = conversation.peerId ? state.profiles[conversation.peerId] : undefined;
  const last = conversation.lastMessage;
  const mine = last?.senderId === state.me?.userId;
  const typers = Object.keys(state.typing[id] ?? {});
  const draft = !active && !typers.length ? draftOf(id) : undefined;
  const unread = conversation.unreadCount > 0 || conversation.markedUnread;
  const online = conversation.peerId && conversation.peerId !== state.me?.userId ? state.presence[conversation.peerId]?.online : false;
  const cancelPress = () => {
    if (press.current) clearTimeout(press.current.timer);
  };
  return (
    <div className="group relative" role="listitem">
    <button
      onClick={() => {
        if (press.current?.fired) {
          press.current = null;
          return;
        }
        if (selecting) onToggle(id);
        else onOpen(id);
      }}
      onContextMenu={(event) => {
        event.preventDefault();
        if (selecting) onToggle(id);
        else onMenu(id, event.clientX, event.clientY);
      }}
      // Touch: hold to start selecting, like the phone apps.
      onPointerDown={(event) => {
        if (event.pointerType !== 'touch') return;
        const hold = { fired: false, timer: setTimeout(() => {
          hold.fired = true;
          navigator.vibrate?.(15);
          onToggle(id);
        }, 450) };
        press.current = hold;
      }}
      onPointerUp={cancelPress}
      onPointerLeave={cancelPress}
      onPointerCancel={cancelPress}
      aria-current={active ? 'true' : undefined}
      aria-pressed={selecting ? selected : undefined}
      className={clsx(
        'relative flex w-full touch-manipulation items-center gap-3 rounded-2xl px-3 py-2.5 text-left transition-colors select-none',
        selected ? 'bg-brand/12' : active ? 'bg-brand-soft' : 'hover:bg-surface-2',
      )}
    >
      <span className="relative shrink-0">
        {conversation.kind === 'group' && !conversation.group?.avatarUrl ? (
          <span className="inline-flex size-[3.25rem] items-center justify-center rounded-full bg-gradient-to-br from-amber-500 to-orange-600 text-white">
            <Users className="size-6" aria-hidden />
          </span>
        ) : (
          <StatusRing peerId={conversation.kind === 'group' || conversation.peerId === state.me?.userId ? null : conversation.peerId ?? null}>
            <Avatar name={title} src={conversation.group?.avatarUrl ?? peer?.avatarUrl} size={52} />
          </StatusRing>
        )}
        {online && !selected && <span className="absolute right-0.5 bottom-0.5 size-3.5 rounded-full border-[2.5px] border-surface bg-success" aria-label={s.online} />}
        <AnimatePresence>
          {selected && (
            <motion.span
              initial={{ scale: 0 }}
              animate={{ scale: 1 }}
              exit={{ scale: 0 }}
              transition={{ type: 'spring', stiffness: 500, damping: 22 }}
              className="bg-brand-gradient absolute -right-0.5 -bottom-0.5 inline-flex size-[1.4rem] items-center justify-center rounded-full border-2 border-surface text-on-brand"
            >
              <Check className="size-3" strokeWidth={3.5} aria-hidden />
            </motion.span>
          )}
        </AnimatePresence>
      </span>
      <span className="min-w-0 flex-1">
        <span className="flex items-baseline justify-between gap-2">
          <span className="truncate text-lg font-normal leading-tight">{title}</span>
          {last && <span className={clsx('shrink-0 text-xs', unread ? 'text-brand' : 'text-subtle')}>{listTime(last.createdAt, locale)}</span>}
        </span>
        <span className="mt-0.5 flex items-center gap-1.5">
          <span className={clsx('flex min-w-0 flex-1 items-center gap-1 truncate text-sm', unread ? 'text-text' : 'text-muted')}>
            {draft ? (
              <span className="truncate">
                <span className="font-medium text-danger">{locale === 'bn' ? 'খসড়া: ' : 'Draft: '}</span>
                {draft.replace(/\s+/g, ' ')}
              </span>
            ) : typers.length ? (
              <span className="truncate font-medium text-success">{conversation.kind === 'group' ? s.typingIn.replace('{name}', nameOf(state, typers[0]!, s.you)) : s.typing}</span>
            ) : last ? (
              <>
                {mine && !last.systemEvent && !last.deletedAt && <Ticks state={state} conversationId={id} messageId={last.id} />}
                {last.expiresAt && <Clock className="size-3.5 shrink-0" aria-hidden />}
                <span className="truncate">
                  {conversation.kind === 'group' && !last.systemEvent && !last.deletedAt && `${nameOf(state, last.senderId, s.you)}: `}
                  {previewText(state, last, conversation.lastBody ?? null, s)}
                </span>
              </>
            ) : (
              <span className="truncate text-subtle">{s.emptyThread}</span>
            )}
          </span>
          {conversation.mutedUntil && <BellOff className="size-4 shrink-0 text-subtle" aria-label={s.mute} />}
          {conversation.archived && <Archive className="size-4 shrink-0 text-subtle" aria-hidden />}
          {conversation.pinned && !unread && <Pin className="size-4 shrink-0 rotate-45 text-subtle" aria-label={s.pinChat} />}
          {unread && (
            <span className={clsx('inline-flex h-5 min-w-5 items-center justify-center rounded-full px-1.5 text-[0.7rem] font-bold text-on-brand', conversation.mutedUntil ? 'bg-subtle' : 'bg-brand-gradient')}>
              {conversation.unreadCount > 0 ? (conversation.unreadCount > 99 ? '99+' : conversation.unreadCount) : ''}
            </span>
          )}
          {/* Room for the hover menu button, so it never covers the badges. */}
          {!selecting && <span className="hidden w-0 transition-[width] group-hover:w-6 sm:block" aria-hidden />}
        </span>
      </span>
    </button>
    {!selecting && (
      <button
        aria-label={locale === 'bn' ? 'আরও' : 'More'}
        aria-haspopup="menu"
        onClick={(event) => {
          const box = event.currentTarget.getBoundingClientRect();
          onMenu(id, box.left, box.bottom + 4);
        }}
        className="absolute right-3 bottom-2.5 hidden size-7 items-center justify-center rounded-full bg-surface-3 text-muted opacity-0 shadow-sm transition-opacity group-hover:opacity-100 focus-visible:opacity-100 hover:text-text sm:inline-flex"
      >
        <ChevronDown className="size-4" aria-hidden />
      </button>
    )}
    </div>
  );
});

export function Ticks({ state, conversationId, messageId, className, seenOutline = 'var(--chat-receipt-outline)' }: {
  state: ChatState;
  conversationId: string;
  messageId: string;
  className?: string;
  seenOutline?: string;
}) {
  const { locale } = useI18n();
  const receipts = state.receipts[conversationId];
  const reached = (mark?: string) => !!mark && mark !== '0' && BigInt(mark) >= BigInt(messageId);
  if (messageId.startsWith('local:')) return <Clock className={clsx('size-3.5 shrink-0', className)} aria-label="sending" />;
  const seen = reached(receipts?.read);
  const delivered = reached(receipts?.delivered);
  const label = seen ? (locale === 'bn' ? 'দেখেছেন' : 'Seen') : delivered ? (locale === 'bn' ? 'পৌঁছেছে' : 'Delivered') : (locale === 'bn' ? 'পাঠানো হয়েছে' : 'Sent');
  const path = seen || delivered ? 'M3 12l4 4 9.5-9.5M11.5 14.5l1.5 1.5 9.5-9.5' : 'm5 12 4 4L19 6';
  return (
    <svg className={clsx('size-4 shrink-0', className)} viewBox="0 0 24 24" fill="none" strokeLinecap="round" strokeLinejoin="round" role="img" aria-label={label}>
      {seen && <path d={path} style={{ stroke: seenOutline }} strokeWidth="2.5" />}
      <path d={path} style={{ stroke: seen ? 'var(--chat-receipt-seen)' : 'currentColor' }} strokeWidth={seen ? 1.8 : 2} />
    </svg>
  );
}

function ConnectionBadge() {
  const { locale } = useI18n();
  const connection = useChat((state) => state.connection);
  if (connection === 'connected') return null;
  const s = chatStrings(locale);
  return (
    <button type="button" onClick={() => { realtime()?.connect(); void loadConversations().catch(() => {}); }} className="mr-1 inline-flex items-center gap-1.5 rounded-full bg-surface-2 px-2.5 py-1 text-xs font-semibold text-muted" aria-label={locale === 'bn' ? 'আবার সংযোগ করুন' : 'Retry connection'}>
      <span className={clsx('size-2 rounded-full', connection === 'offline' ? 'bg-danger' : 'bg-warning')} />
      <span role="status">{connection === 'offline' ? (locale === 'bn' ? 'আবার চেষ্টা' : 'Retry') : s.connecting}</span>
    </button>
  );
}

function ListSkeleton() {
  return (
    <div className="space-y-1 px-1" aria-hidden>
      {Array.from({ length: 7 }, (_, index) => (
        <div key={index} className="flex items-center gap-3 px-3 py-2.5">
          <div className="size-[3.25rem] animate-pulse rounded-full bg-surface-3" />
          <div className="flex-1 space-y-2">
            <div className="h-3.5 animate-pulse rounded bg-surface-3" style={{ width: `${45 + ((index * 17) % 35)}%` }} />
            <div className="h-3 animate-pulse rounded bg-surface-2" style={{ width: `${30 + ((index * 23) % 45)}%` }} />
          </div>
        </div>
      ))}
    </div>
  );
}

/**
 * Like Messenger and WhatsApp: a coloured ring around someone who posted a status you haven't seen,
 * grey once you've seen it all. Tapping the photo opens their status.
 */
function StatusRing({ peerId, children }: { peerId: string | null; children: React.ReactNode }) {
  const router = useRouter();
  const ring = useStatus((state) => {
    if (!peerId || state.muted.includes(peerId)) return null;
    const group = state.groups.find((g) => g.ownerId === peerId);
    return group ? (group.allViewed ? 'seen' : 'new') : null;
  });
  if (!ring) return <>{children}</>;
  return (
    <span
      role="button"
      tabIndex={-1}
      aria-label={ring === 'new' ? 'New status' : 'Status'}
      onClick={(event) => {
        event.stopPropagation();
        router.push(`/app/status?u=${peerId}`);
      }}
      className={clsx(
        'relative -m-[3px] inline-flex rounded-full p-[3px] transition-transform active:scale-95',
        ring === 'new' ? 'bg-[conic-gradient(from_200deg,#f59e0b,#f97316,#ec4899,#f59e0b)]' : 'bg-slate-300 dark:bg-slate-600',
      )}
    >
      <span className="inline-flex rounded-full bg-surface p-[2px]">{children}</span>
    </span>
  );
}
