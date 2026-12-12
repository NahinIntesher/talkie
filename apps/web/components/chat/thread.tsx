'use client';

import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useRouter, useSearchParams } from 'next/navigation';
import { NewChatDialog } from './new-chat-dialog';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { Archive, ArrowLeft, BellOff, BellRing, ChevronDown, ChevronUp, Copy, Images, List, Search, UserPlus, UsersRound, Eraser, ReplyAll, MailOpen, MoreVertical, Palette, Phone, Pin, PinOff, Reply, Trash2, Users, Video, X } from 'lucide-react';
import { DELETE_FOR_EVERYONE_WINDOW_MS, MAX_PINS, type AttachmentRef, type PinDuration, type PollBody } from '@talkie/contracts';
import { Avatar, Button, IconButton } from '@/components/ui/primitives';
import { Dialog, Menu } from '@/components/ui/overlay';
import { ChatPicker } from './chat-picker';
import { MediaDialog } from './media-dialog';
import { useToast } from '@/components/ui/toast';
import { api, ApiError } from '@/lib/api';
import { useI18n } from '@/lib/i18n';
import { conversationTitle, nameOf, pinExpired, useChat, type ChatMessage, type ChatPin } from '@/lib/chat/store';
import { chatStrings, dayLabel, lastSeenText } from '@/lib/chat/strings';
import * as engine from '@/lib/chat/engine';
import { startCall } from '@/lib/call/engine';
import { Composer } from './composer';
import { PollDialog } from './compose-extras';
import { ShareMessageDialog } from './share-message-dialog';
import { ChatThemePicker, chatThemeStyle, useChatTheme } from './chat-theme';
import Link from 'next/link';
import { MessageBubble, QUICK_REACTIONS, type BubbleActions } from './message-bubble';
import { previewText } from './text';
import { stopVoice } from '@/lib/chat/voice-playback';

const canSelect = (message: ChatMessage) => message.kind !== 'system' && !message.local && !message.id.startsWith('local:');
const pinCopy = {
  en: {
    list: 'Pinned messages', view: 'View pinned messages', empty: 'No pinned messages', one: 'Pinned message',
    pinOne: 'Pin message', pinMany: 'Pin messages', day: 'For 24 hours', week: 'For 7 days', permanent: 'Until unpinned',
    limit: 'You can pin up to 10 messages. Unpin a message to make room.', expired: 'Expires',
    saved: 'Messages pinned', removed: 'Messages unpinned',
  },
  bn: {
    list: 'পিন করা বার্তা', view: 'সব পিন দেখুন', empty: 'পিন করা বার্তা নেই', one: 'পিন করা বার্তা',
    pinOne: 'বার্তা পিন করুন', pinMany: 'বার্তাগুলো পিন করুন', day: '২৪ ঘণ্টার জন্য', week: '৭ দিনের জন্য', permanent: 'পিন না সরানো পর্যন্ত',
    limit: 'সর্বোচ্চ ১০টি বার্তা পিন করা যাবে। আগে একটি পিন সরান।', expired: 'মেয়াদ',
    saved: 'বার্তা পিন হয়েছে', removed: 'পিন সরানো হয়েছে',
  },
};

export function Thread({ conversationId, onBack, onInfo }: { conversationId: string; onBack: () => void; onInfo: () => void }) {
  useEffect(() => () => stopVoice(conversationId), [conversationId]);
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const pinText = pinCopy[locale];
  const toast = useToast();
  const state = useChat();
  const conversation = state.conversations[conversationId];
  const thread = state.threads[conversationId];
  const members = state.members[conversationId];
  const me = state.me?.userId;
  const { preset } = useChatTheme(me, conversationId);
  const [themeOpen, setThemeOpen] = useState(false);
  const [newGroup, setNewGroup] = useState(false);
  const themeLabel = locale === 'bn' ? 'চ্যাট থিম' : 'Chat theme';
  const scroller = useRef<HTMLDivElement>(null);
  const atBottom = useRef(true);
  const [showJump, setShowJump] = useState(false);
  const [replyTo, setReplyTo] = useState<ChatMessage | null>(null);
  const [editing, setEditing] = useState<ChatMessage | null>(null);
  const [editingPoll, setEditingPoll] = useState<ChatMessage | null>(null);
  const [sharing, setSharing] = useState<{ attachments: AttachmentRef[]; text?: string } | null>(null);
  const [forwarding, setForwarding] = useState<ChatMessage[] | null>(null);
  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [reactionsBelow, setReactionsBelow] = useState(false);
  const [bulkDelete, setBulkDelete] = useState(false);
  const [processingSelection, setProcessingSelection] = useState(false);
  const [pinListOpen, setPinListOpen] = useState(false);
  const [pinDraft, setPinDraft] = useState<string[] | null>(null);
  const [pinDuration, setPinDuration] = useState<PinDuration>(604_800);
  const press = useRef<{ timer: ReturnType<typeof setTimeout>; x: number; y: number } | null>(null);
  const suppressClick = useRef(false);
  const [deleting, setDeleting] = useState<ChatMessage | null>(null);
  const [deletingChat, setDeletingChat] = useState(false);
  const [info, setInfo] = useState<{ message: ChatMessage; readBy: string[]; deliveredTo: string[] } | null>(null);
  const [highlight, setHighlight] = useState<string | null>(null);
  const [unreadMark, setUnreadMark] = useState<string | null>(null);
  const loadingOlder = useRef(false);
  const scrollIntent = useRef(0);
  const [dropped, setDropped] = useState<File[]>([]);
  const [dragging, setDragging] = useState(false);
  const [mediaOpen, setMediaOpen] = useState(false);
  // Search in this chat: newest match first, up/down step through them.
  const [searching, setSearching] = useState(false);
  const [query, setQuery] = useState('');
  const [hits, setHits] = useState<string[]>([]);
  const [hitIndex, setHitIndex] = useState(0);
  const [searchBusy, setSearchBusy] = useState(false);

  // Remember where unread messages began when the chat was opened.
  useEffect(() => {
    setReplyTo(null);
    setEditing(null);
    setPinDraft(null);
    setPinListOpen(false);
    const summary = useChat.getState().conversations[conversationId];
    if (!summary?.unreadCount) return setUnreadMark(null);
    const items = useChat.getState().threads[conversationId]?.items ?? [];
    const others = items.filter((m) => m.senderId !== me && m.kind !== 'system');
    setUnreadMark(others[others.length - summary.unreadCount]?.id ?? null);
  }, [conversationId, me, thread?.loaded]);

  const items = thread?.items ?? [];
  const selected = items.filter((message) => selectedIds.includes(message.id) && canSelect(message));
  const selecting = selected.length > 0;
  const reactionId = selected.length === 1 && !selected[0]?.deletedAt && selected[0]?.kind !== 'call' ? selected[0]?.id : undefined;
  const placeReactions = useCallback(() => {
    const list = scroller.current;
    const anchor = list?.querySelector('[data-reaction-anchor]');
    if (list && anchor) setReactionsBelow(anchor.getBoundingClientRect().top - list.getBoundingClientRect().top < 56);
  }, []);
  useLayoutEffect(() => {
    if (reactionId) placeReactions();
  }, [reactionId, placeReactions]);
  const clearSelection = useCallback(() => setSelectedIds([]), []);
  const toggleSelection = useCallback((message: ChatMessage) => {
    setSelectedIds((ids) => ids.includes(message.id) ? ids.filter((id) => id !== message.id) : [...ids, message.id]);
  }, []);
  const cancelPress = useCallback(() => {
    if (press.current) clearTimeout(press.current.timer);
    press.current = null;
  }, []);
  useEffect(() => cancelPress, [cancelPress]);
  useEffect(() => {
    if (!selecting || bulkDelete || forwarding || processingSelection || pinDraft || pinListOpen) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') clearSelection();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [selecting, bulkDelete, forwarding, processingSelection, pinDraft, pinListOpen, clearSelection]);
  const lastId = items.at(-1)?.id;
  const previousTail = useRef(lastId);

  // Stick to the bottom when new messages arrive while already at the bottom (or when I send).
  useLayoutEffect(() => {
    const el = scroller.current;
    const before = previousTail.current;
    previousTail.current = lastId;
    if (!el) return;
    const last = items.at(-1);
    const removedTail = before && lastId && /^\d+$/.test(before) && !last?.local && BigInt(lastId) < BigInt(before);
    if (atBottom.current || (last?.senderId === me && !removedTail)) el.scrollTop = el.scrollHeight;
    else if (!removedTail) setShowJump(true);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [lastId]);

  useLayoutEffect(() => {
    const el = scroller.current;
    if (el) el.scrollTop = el.scrollHeight;
    atBottom.current = true;
    setShowJump(false);
  }, [conversationId, thread?.loaded]);

  const fetchOlder = async () => {
    const el = scroller.current;
    if (!el || loadingOlder.current) return;
    loadingOlder.current = true;
    const before = el.scrollHeight;
    const position = el.scrollTop;
    const intent = scrollIntent.current;
    const loaded = await engine.loadOlder(conversationId);
    requestAnimationFrame(() => {
      if (loaded && scroller.current === el && scrollIntent.current === intent) el.scrollTop = position + el.scrollHeight - before;
      loadingOlder.current = false;
    });
  };

  const onScroll = () => {
    const el = scroller.current;
    if (!el) return;
    if (reactionId) placeReactions();
    atBottom.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80;
    setShowJump(!atBottom.current);
    if (atBottom.current) {
      setShowJump(false);
      engine.markRead(conversationId);
    }
    if (el.scrollTop < 200 && thread?.hasMore && !thread.pageFailed) void fetchOlder();
  };

  const jumpTo = useCallback(
    async (messageId: string) => {
      const list = scroller.current;
      if (!list || !/^\d+$/.test(messageId)) return;
      const intent = ++scrollIntent.current;
      const current = () => scroller.current === list && scrollIntent.current === intent && useChat.getState().activeId === conversationId;
      const findTarget = () => list.querySelector<HTMLElement>(`#m-${CSS.escape(messageId)}`);
      const frame = () => new Promise<void>((resolve) => requestAnimationFrame(() => resolve()));
      let target = findTarget();
      let previousOldest: string | undefined;
      while (!target && current()) {
        const loaded = useChat.getState().threads[conversationId];
        const oldest = loaded?.items.find((message) => !message.local)?.id;
        if (loaded?.items.some((message) => message.id === messageId)) {
          await frame();
          target = findTarget();
          break;
        }
        if (!loaded?.hasMore || !oldest || oldest === previousOldest || BigInt(messageId) >= BigInt(oldest)) break;
        previousOldest = oldest;
        if (!await engine.loadOlder(conversationId)) break;
        await frame();
        target = findTarget();
      }
      if (!current()) return;
      if (!target) {
        toast(locale === 'bn' ? 'মূল বার্তাটি পাওয়া যায়নি।' : 'The original message is unavailable.');
        return;
      }
      target.scrollIntoView({ behavior: 'smooth', block: 'center' });
      setHighlight(messageId);
      setTimeout(() => {
        if (current()) setHighlight((value) => value === messageId ? null : value);
      }, 1600);
    },
    [conversationId, locale, toast],
  );

  // A message picked elsewhere (such as from starred messages) arrives as ?m=; scroll to it once the chat has loaded.
  const searchParams = useSearchParams();
  const router = useRouter();
  const focusId = searchParams.get('m');
  const loaded = !!thread?.items.length;
  useEffect(() => {
    if (!focusId || !loaded) return;
    const timer = setTimeout(() => {
      void jumpTo(focusId);
      router.replace(`/app?c=${conversationId}`, { scroll: false });
    }, 120);
    return () => clearTimeout(timer);
  }, [focusId, loaded, jumpTo, router, conversationId]);

  const runSearch = useCallback(async () => {
    const needle = query.trim().toLowerCase();
    const find = () => [...(useChat.getState().threads[conversationId]?.items ?? [])].reverse()
      .filter((m) => !m.deletedAt && m.kind !== 'system' && m.kind !== 'call' && (
        (m.body?.text ?? '').toLowerCase().includes(needle) ||
        ((m.body?.attachments as Array<{ name?: string }> | undefined) ?? []).some((a) => (a.name ?? '').toLowerCase().includes(needle))))
      .map((m) => m.id);
    if (!needle) { setHits([]); return; }
    let found = find();
    if (!found.length) {
      setSearchBusy(true);
      for (let page = 0; page < 12 && !found.length && useChat.getState().threads[conversationId]?.hasMore; page++) {
        if (!await engine.loadOlder(conversationId)) break;
        found = find();
      }
      setSearchBusy(false);
    }
    setHits(found);
    setHitIndex(0);
    if (found[0]) void jumpTo(found[0]);
    else toast(locale === 'bn' ? 'কিছু পাওয়া যায়নি' : 'No results', 'info');
  }, [query, conversationId, jumpTo, toast, locale]);
  const stepSearch = (by: number) => {
    const next = Math.min(hits.length - 1, Math.max(0, hitIndex + by));
    setHitIndex(next);
    if (hits[next]) void jumpTo(hits[next]);
  };
  const closeSearch = () => { setSearching(false); setQuery(''); setHits([]); };

  const fail = useCallback((error: unknown) => toast(error instanceof ApiError && error.code !== 'network' ? error.message : locale === 'bn' ? 'কিছু একটা সমস্যা হয়েছে।' : 'Something went wrong.', 'error'), [toast, locale]);

  const applyPinChange = useCallback(async (ids: string[], pinned: boolean, seconds: PinDuration) => {
    setProcessingSelection(true);
    try {
      await engine.changePins(conversationId, ids, pinned, seconds);
      setPinDraft(null);
      clearSelection();
      toast(pinned ? pinText.saved : pinText.removed, 'success');
    } catch (error) {
      if (error instanceof ApiError && error.details?.reason === 'pin_limit') toast(pinText.limit, 'error');
      else fail(error);
    } finally {
      setProcessingSelection(false);
    }
  }, [conversationId, clearSelection, pinText, toast, fail]);

  const changePins = useCallback((ids: string[], pinned: boolean) => {
    const now = Date.now();
    const current = new Set((useChat.getState().pins[conversationId] ?? []).filter((pin) => !pinExpired(pin, now)).map((pin) => pin.id));
    const targets = ids.filter((id) => current.has(id) !== pinned);
    if (!targets.length || processingSelection) return;
    if (!pinned) {
      void applyPinChange(targets, false, null);
      return;
    }
    if (current.size + targets.length > MAX_PINS) {
      toast(pinText.limit, 'error');
      return;
    }
    setPinDuration(604_800);
    setPinDraft(targets);
  }, [conversationId, processingSelection, applyPinChange, pinText, toast]);

  const actions = useMemo<BubbleActions>(
    () => ({
      reply: (message) => {
        setEditing(null);
        setReplyTo(message);
      },
      edit: (message) => {
        if (message.kind === 'poll') setEditingPoll(message);
        else {
          setReplyTo(null);
          setEditing(message);
        }
      },
      remove: (message) => setDeleting(message),
      react: (message, emoji) => void engine.react(conversationId, message.id, emoji).catch(fail),
      star: (message) => void engine.star(conversationId, message.id, !message.starred).catch(fail),
      pin: (message, pinned) => changePins([message.id], pinned),
      info: async (message) => {
        try {
          const data = await api<{ readBy: string[]; deliveredTo: string[] }>(`/chat/messages/${message.id}/info`);
          await engine.loadProfiles([...data.readBy, ...data.deliveredTo]);
          setInfo({ message, ...data });
        } catch (error) {
          fail(error);
        }
      },
      retry: (message) => void engine.retrySend(message).catch(fail),
      jumpTo: (id) => void jumpTo(id),
      copy: (text) => void navigator.clipboard.writeText(text).then(() => toast(s.copied, 'success')),
      share: (message) => {
        const text = message.body?.text;
        const attachments = message.body?.attachments as AttachmentRef[] | undefined;
        if (attachments?.length) setSharing({ attachments, text });
        else if (text) void navigator.share({ text }).catch((error) => { if (!(error instanceof DOMException && error.name === 'AbortError')) fail(error); });
      },
      forward: (message) => setForwarding([message]),
      select: toggleSelection,
    }),
    [conversationId, fail, jumpTo, toast, s.copied, toggleSelection, changePins],
  );

  if (!conversation) return (
    <div className="flex flex-1 flex-col items-center justify-center gap-3 px-5 text-center" role="status">
      {thread?.pageFailed ? (
        <>
          <p className="text-sm text-muted">{locale === 'bn' ? 'চ্যাট খোলা যায়নি' : 'Couldn’t open the chat'}</p>
          <Button onClick={() => void engine.openConversation(conversationId)}>{locale === 'bn' ? 'আবার চেষ্টা করুন' : 'Try again'}</Button>
        </>
      ) : <span className="size-8 animate-spin rounded-full border-[3px] border-brand/25 border-t-brand" aria-label={locale === 'bn' ? 'লোড হচ্ছে' : 'Opening chat'} />}
      <Button onClick={onBack}>{locale === 'bn' ? 'চ্যাটের তালিকা' : 'Back to chats'}</Button>
    </div>
  );
  const self = conversation.peerId != null && conversation.peerId === me;
  const title = conversationTitle(state, conversation, s.you);
  const peer = conversation.peerId ? state.profiles[conversation.peerId] : undefined;
  const typers = Object.keys(state.typing[conversationId] ?? {}).filter((id) => id !== me);
  const myRole = members?.find((m) => m.userId === me)?.role ?? conversation.role;
  const isAdmin = myRole === 'admin' || myRole === 'owner';
  const canAddMembers = conversation.kind === 'group' && conversation.active && (isAdmin || conversation.group?.addMemberPolicy === 'all');
  const canManagePins = conversation.active && (isAdmin || conversation.group?.editInfoPolicy !== 'admins');
  const pins = (state.pins[conversationId] ?? []).filter((pin) => !pinExpired(pin, Date.now()));
  const pinnedIds = new Set(pins.map((pin) => pin.id));
  const canPinSelection = canManagePins && selecting && selected.every((message) => !message.deletedAt);
  const unpinSelection = canPinSelection && selected.every((message) => pinnedIds.has(message.id));
  const pinPreview = (pin: ChatPin) => {
    const message = items.find((item) => item.id === pin.id) ?? pin.message;
    return message ? previewText(state, message, message.body, s) || pinText.one : pinText.one;
  };

  const subtitle = (() => {
    if (typers.length) return conversation.kind === 'group' ? s.typingIn.replace('{name}', nameOf(state, typers[0]!, s.you)) : s.typing;
    if (conversation.kind === 'group')
      return (members ?? []).map((m) => nameOf(state, m.userId, s.you)).slice(0, 8).join(', ') || s.members.replace('{n}', String(conversation.group?.memberCount ?? ''));
    if (self) return s.selfChatHint;
    if (conversation.peerId && state.presence[conversation.peerId]?.online) return s.online;
    const seen = state.presence[conversation.peerId ?? '']?.lastSeenAt ?? peer?.lastSeenAt;
    return seen ? lastSeenText(seen, locale) : peer ? `@${peer.username}` : '';
  })();

  const disabledReason = !conversation.active
    ? s.leftNotice
    : peer?.blockedByMe
      ? s.blockedNotice
      : conversation.group?.sendPolicy === 'admins' && !isAdmin
        ? s.adminsOnly
        : null;

  const muted = !!conversation.mutedUntil;
  const now = Date.now();
  const canDeleteAllForEveryone = selected.every((message) => !message.deletedAt && (message.senderId === me
    ? now - new Date(message.createdAt).getTime() < DELETE_FOR_EVERYONE_WINDOW_MS
    : conversation.kind === 'group' && isAdmin && conversation.active));
  const runOnMessages = async (messages: ChatMessage[], run: (message: ChatMessage) => Promise<unknown>) => {
    setProcessingSelection(true);
    try {
      for (const message of messages) {
        await run(message);
        setSelectedIds((ids) => ids.filter((id) => id !== message.id));
      }
      return true;
    } catch (error) {
      fail(error);
      return false;
    } finally {
      setProcessingSelection(false);
    }
  };

  const selectionLabel = locale === 'bn' ? `${selected.length.toLocaleString('bn-BD')} নির্বাচিত` : `${selected.length} selected`;
  const clearSelectionLabel = locale === 'bn' ? 'নির্বাচন বাতিল করুন' : 'Clear selection';
  const forwardLabel = locale === 'bn' ? 'ফরওয়ার্ড' : 'Forward';

  return (
    <section
      className="relative flex h-full min-w-0 flex-1 flex-col"
      data-custom-chat-theme=""
      style={chatThemeStyle(preset)}
      aria-label={title}
      onDragEnter={(event) => {
        if (event.dataTransfer.types.includes('Files') && !disabledReason) setDragging(true);
      }}
      onDragOver={(event) => {
        if (event.dataTransfer.types.includes('Files') && !disabledReason) event.preventDefault();
      }}
      onDragLeave={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget as Node)) setDragging(false);
      }}
      onDrop={(event) => {
        setDragging(false);
        if (!event.dataTransfer.files.length || disabledReason) return;
        event.preventDefault();
        setDropped([...event.dataTransfer.files]);
      }}
    >
      {dragging && (
        <div className="pointer-events-none absolute inset-3 z-40 flex items-center justify-center rounded-3xl border-4 border-dashed border-brand bg-brand-soft/85 backdrop-blur-sm">
          <p className="text-xl font-extrabold text-brand">{s.dropFiles}</p>
        </div>
      )}
      {/* Header */}
      {selecting ? (
        <header className="z-10 flex h-16 shrink-0 items-center gap-2 border-b border-border bg-surface px-2 sm:px-4">
          <IconButton label={clearSelectionLabel} onClick={clearSelection} disabled={processingSelection}><X className="size-5" /></IconButton>
          <span className="flex-1 font-bold" role="status">{selectionLabel}</span>
          {selected.length === 1 && <IconButton label={s.reply} disabled={processingSelection} onClick={() => { actions.reply(selected[0]!); clearSelection(); }}><Reply className="size-5" /></IconButton>}
          {selected.every((message) => !!message.body?.text) && <IconButton label={s.copy} disabled={processingSelection} onClick={() => {
            void navigator.clipboard.writeText(selected.map((message) => message.body!.text!).join('\n')).then(() => {
              toast(s.copied, 'success');
              clearSelection();
            }).catch(fail);
          }}><Copy className="size-5" /></IconButton>}
          {selected.every(engine.canForward) && <IconButton label={forwardLabel} disabled={processingSelection} onClick={() => setForwarding(selected)}><ReplyAll className="size-5 -scale-x-100" /></IconButton>}
          {canPinSelection && <IconButton label={unpinSelection ? s.unpin : s.pin} disabled={processingSelection}
            onClick={() => changePins(selected.map((message) => message.id), !unpinSelection)}>
            {unpinSelection ? <PinOff className="size-5" /> : <Pin className="size-5" />}
          </IconButton>}
          <IconButton label={s.delete} disabled={processingSelection} onClick={() => setBulkDelete(true)}><Trash2 className="size-5" /></IconButton>
        </header>
      ) : searching ? (
        <header className="z-10 flex h-16 shrink-0 items-center gap-1.5 border-b border-border bg-surface/95 px-2 backdrop-blur sm:px-4">
          <IconButton label={locale === 'bn' ? 'খোঁজা বন্ধ করুন' : 'Close search'} onClick={closeSearch}><ArrowLeft className="size-5" /></IconButton>
          <form className="flex min-w-0 flex-1" onSubmit={(event) => { event.preventDefault(); void runSearch(); }}>
            <input autoFocus value={query} onChange={(event) => { setQuery(event.target.value); setHits([]); }} onKeyDown={(event) => event.key === 'Escape' && closeSearch()}
              placeholder={locale === 'bn' ? 'এই চ্যাটে খুঁজুন…' : 'Search…'} aria-label={locale === 'bn' ? 'এই চ্যাটে খুঁজুন' : 'Search this chat'}
              className="h-10 min-w-0 flex-1 rounded-xl bg-surface-2 px-3 text-sm outline-none focus:ring-2 focus:ring-[var(--ring)]" />
          </form>
          {searchBusy ? <span className="size-5 animate-spin rounded-full border-2 border-brand border-t-transparent" aria-hidden />
            : hits.length > 0 && <span className="px-1 text-sm font-bold text-muted tabular-nums">{(hitIndex + 1).toLocaleString(locale === 'bn' ? 'bn-BD' : 'en')}/{hits.length.toLocaleString(locale === 'bn' ? 'bn-BD' : 'en')}</span>}
          <IconButton label={locale === 'bn' ? 'আগের মিল' : 'Older match'} disabled={hitIndex >= hits.length - 1} onClick={() => stepSearch(1)}><ChevronUp className="size-5" /></IconButton>
          <IconButton label={locale === 'bn' ? 'পরের মিল' : 'Newer match'} disabled={hitIndex <= 0} onClick={() => stepSearch(-1)}><ChevronDown className="size-5" /></IconButton>
        </header>
      ) : <header className="z-10 flex h-16 shrink-0 items-center gap-2 border-b border-border bg-surface/95 px-2 backdrop-blur sm:px-4">
        <IconButton label={s.cancel} onClick={onBack} className="md:hidden">
          <ArrowLeft className="size-5" />
        </IconButton>
        <button onClick={onInfo} className="flex min-w-0 flex-1 items-center gap-3 rounded-2xl px-1.5 py-1 text-left transition-colors hover:bg-surface-2">
          {conversation.kind === 'group' && !conversation.group?.avatarUrl ? (
            <span className="inline-flex size-10 shrink-0 items-center justify-center rounded-full bg-gradient-to-br from-amber-500 to-orange-600 text-white">
              <Users className="size-5" aria-hidden />
            </span>
          ) : (
            <Avatar name={title} src={conversation.group?.avatarUrl ?? peer?.avatarUrl} size={40} />
          )}
          <span className="min-w-0">
            <span className="block truncate text-lg font-normal leading-tight">{title}</span>
            <AnimatePresence mode="wait" initial={false}>
              <motion.span key={subtitle} initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -4 }} transition={{ duration: 0.15 }} className={clsx('block truncate text-xs', typers.length || subtitle === s.online ? 'text-success' : 'text-subtle')}>
                {subtitle}
              </motion.span>
            </AnimatePresence>
          </span>
        </button>
        {!self && <><IconButton label={locale === 'bn' ? 'ভিডিও কল' : 'Video call'} disabled={!!disabledReason} onClick={() => void startCall(conversationId, 'video').then((error) => error && toast(error, 'error'))}>
          <Video className="size-5" />
        </IconButton>
        <IconButton label={locale === 'bn' ? 'ভয়েস কল' : 'Voice call'} disabled={!!disabledReason} onClick={() => void startCall(conversationId, 'audio').then((error) => error && toast(error, 'error'))}>
          <Phone className="size-5" />
        </IconButton></>}
        <Menu
          label={s.info}
          trigger={(props) => (
            <IconButton label={s.info} {...props}>
              <MoreVertical className="size-5" />
            </IconButton>
          )}
          items={[
            ...(canAddMembers ? [{ label: locale === 'bn' ? 'সদস্য যোগ করুন' : 'Add members', icon: <UserPlus />, onSelect: onInfo }] : []),
            ...(conversation.kind === 'direct' && !self ? [{ label: locale === 'bn' ? 'নতুন গ্রুপ' : 'New group', icon: <UsersRound />, onSelect: () => setNewGroup(true) }] : []),
            { label: self ? s.info : conversation.kind === 'group' ? s.groupInfo : s.contactInfo, icon: <Users />, onSelect: onInfo },
            { label: locale === 'bn' ? 'খুঁজুন' : 'Search', icon: <Search />, onSelect: () => setSearching(true) },
            { label: conversation.kind === 'group' ? (locale === 'bn' ? 'গ্রুপের মিডিয়া' : 'Group media') : (locale === 'bn' ? 'মিডিয়া, লিংক ও ডকস' : 'Media, links and docs'), icon: <Images />, onSelect: () => setMediaOpen(true) },
            { label: themeLabel, icon: <Palette />, onSelect: () => setThemeOpen(true) },
            { label: muted ? s.unmute : s.mute, icon: muted ? <BellRing /> : <BellOff />, onSelect: () => void engine.updateSettings(conversationId, { mutedUntil: muted ? null : new Date(Date.now() + 8 * 3600_000).toISOString() }).catch(fail) },
            { label: conversation.pinned ? s.unpinChat : s.pinChat, icon: conversation.pinned ? <PinOff /> : <Pin />, onSelect: () => void engine.updateSettings(conversationId, { pinned: !conversation.pinned }).catch(fail) },
            {
              label: conversation.archived ? s.unarchive : s.archive,
              icon: <Archive />,
              onSelect: () => {
                const archiving = !conversation.archived;
                void engine
                  .updateSettings(conversationId, { archived: archiving })
                  .then(() => {
                    if (!archiving) return;
                    onBack();
                    toast(s.chatArchived, 'success', { label: s.undo, onClick: () => void engine.updateSettings(conversationId, { archived: false }).catch(fail) });
                  })
                  .catch(fail);
              },
            },
            { label: s.markUnread, icon: <MailOpen />, onSelect: () => void engine.updateSettings(conversationId, { markedUnread: true }).then(onBack).catch(fail) },
            {
              label: s.clear,
              icon: <Eraser />,
              danger: true,
              onSelect: async () => {
                await engine.clearConversation(conversationId).catch(fail);
              },
            },
            ...(conversation.kind === 'direct' || !conversation.active
              ? [{ label: s.deleteChat, icon: <Trash2 />, danger: true, onSelect: () => setDeletingChat(true) }]
              : []),
          ]}
        />
      </header>}

      {/* Pinned messages */}
      {pins.length > 0 && !selecting && !searching && (
        <div className="flex shrink-0 items-center gap-1 border-b border-border bg-surface pr-2">
          <button type="button" onClick={() => void jumpTo(pins[0]!.id)} className="flex min-h-12 min-w-0 flex-1 items-center gap-3 px-4 py-2 text-left transition-colors hover:bg-surface-2">
            <Pin className="size-4 shrink-0 text-brand" aria-hidden />
            <span className="min-w-0">
              <span className="block text-xs font-semibold text-brand">{pins.length === 1 ? pinText.one : `${pinText.list} · ${pins.length.toLocaleString(locale === 'bn' ? 'bn-BD' : 'en')}`}</span>
              <span className="block truncate text-sm text-text">{pinPreview(pins[0]!)}</span>
            </span>
          </button>
          <IconButton label={pinText.view} onClick={() => setPinListOpen(true)}><List className="size-5" /></IconButton>
        </div>
      )}
      <Dialog open={pinListOpen} onClose={() => setPinListOpen(false)} title={pinText.list}>
        <ul className="min-h-0 divide-y divide-border overflow-y-auto px-4 pb-5">
          {!pins.length && <li className="p-3 text-sm text-muted">{pinText.empty}</li>}
          {pins.map((pin) => (
            <li key={pin.id} className="flex items-center gap-1">
              <button type="button" onClick={() => { setPinListOpen(false); void jumpTo(pin.id); }}
                className="min-w-0 flex-1 rounded-xl px-3 py-2.5 text-left hover:bg-surface-2">
                <span className="block truncate text-sm text-text">{pinPreview(pin)}</span>
                <span className="block text-xs text-muted">{pin.expiresAt
                  ? `${pinText.expired} ${new Intl.DateTimeFormat(locale === 'bn' ? 'bn-BD' : 'en', { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(pin.expiresAt))}`
                  : pinText.permanent}</span>
              </button>
              {canManagePins && <IconButton label={s.unpin} disabled={processingSelection}
                onClick={() => changePins([pin.id], false)}><PinOff className="size-4" /></IconButton>}
            </li>
          ))}
        </ul>
      </Dialog>
      <Dialog open={pinDraft !== null} onClose={() => { if (!processingSelection) setPinDraft(null); }}
        title={pinDraft?.length === 1 ? pinText.pinOne : pinText.pinMany}>
        <form className="space-y-3 px-5 pb-5" onSubmit={(event) => { event.preventDefault(); if (pinDraft) void applyPinChange(pinDraft, true, pinDuration); }}>
          <fieldset disabled={processingSelection} className="space-y-1">
            {([[86_400, pinText.day], [604_800, pinText.week], [null, pinText.permanent]] as const).map(([seconds, label]) => (
              <label key={label} className="flex min-h-11 cursor-pointer items-center gap-3 rounded-xl bg-surface-2 px-3 text-sm text-text">
                <input type="radio" name="pin-duration" checked={pinDuration === seconds} onChange={() => setPinDuration(seconds)} className="size-4 accent-current" />
                {label}
              </label>
            ))}
          </fieldset>
          <Button type="submit" block loading={processingSelection}>{s.pin}</Button>
        </form>
      </Dialog>

      {/* Messages */}
      {me && <Dialog open={themeOpen} onClose={() => setThemeOpen(false)} title={themeLabel}>
        <div className="px-4 pb-4 sm:px-5 sm:pb-5"><ChatThemePicker user={me} conversation={conversationId} onSelect={() => setThemeOpen(false)} /></div>
      </Dialog>}
      <div ref={scroller} onScroll={onScroll} className="chat-wallpaper scrollbar-thin [overflow-anchor:none] relative flex-1 overflow-y-auto overscroll-contain py-3" role="log" aria-live="polite" aria-relevant="additions">
        {!thread?.loaded && items.length === 0 && (
          <div className="flex h-full flex-col items-center justify-center gap-3 px-5 text-center" role="status">
            {thread?.pageFailed ? (
              <>
                <p className="text-sm text-muted">{locale === 'bn' ? 'চ্যাটের বার্তা লোড করা যায়নি' : 'Chat messages couldn’t load'}</p>
                <Button onClick={() => void engine.openConversation(conversationId)}>{locale === 'bn' ? 'আবার চেষ্টা করুন' : 'Try again'}</Button>
              </>
            ) : <span className="size-8 animate-spin rounded-full border-[3px] border-brand/25 border-t-brand" aria-label={locale === 'bn' ? 'লোড হচ্ছে' : 'Loading messages'} />}
          </div>
        )}
        {thread?.loaded && thread.hasMore && (
          <div className="flex min-h-10 items-center justify-center">
            {thread.loadingPage
              ? <span className="size-5 animate-spin rounded-full border-2 border-brand/25 border-t-brand" role="status" aria-label={locale === 'bn' ? 'লোড হচ্ছে' : 'Loading older messages'} />
              : <button type="button" className="rounded-lg px-3 py-2 text-sm font-semibold text-brand hover:bg-surface" onClick={() => void fetchOlder()}>
                  {thread.pageFailed
                    ? (locale === 'bn' ? 'পুরোনো বার্তা আবার লোড করুন' : 'Retry loading older messages')
                    : (locale === 'bn' ? 'পুরোনো বার্তা দেখুন' : 'Load older messages')}
                </button>}
          </div>
        )}
        {items.some(m => m.unreadable === 'not_for_this_device') && <Link href="/app/settings?section=devices" className="mx-auto my-2 block w-fit rounded-xl bg-surface px-4 py-2 text-sm font-bold text-brand">{locale === 'bn' ? 'এই ডিভাইসে পুরোনো বার্তা খুলতে ব্যাকআপ দেখুন' : 'Check backup to open older messages'}</Link>}
        {items.map((message, index) => {
          const previous = items[index - 1];
          const next = items[index + 1];
          const day = dayLabel(message.createdAt, locale);
          const newDay = !previous || dayLabel(previous.createdAt, locale) !== day;
          const selectable = canSelect(message);
          const checked = selectable && selectedIds.includes(message.id);
          const canReact = checked && selected.length === 1 && message.kind !== 'call';
          const myReaction = canReact ? message.reactions.find((reaction) => me && reaction.userIds.includes(me))?.emoji : null;
          const sameRun = (a?: ChatMessage, b?: ChatMessage) =>
            !!a && !!b && a.senderId === b.senderId && a.kind !== 'system' && b.kind !== 'system' && a.kind !== 'call' && b.kind !== 'call' && Math.abs(new Date(a.createdAt).getTime() - new Date(b.createdAt).getTime()) < 5 * 60_000;
          return (
            <div key={message.id}>
              {newDay && (
                <div className="sticky top-1 z-[5] my-3 flex justify-center">
                  <span className="rounded-xl bg-surface/95 px-3 py-1 text-xs text-muted shadow-soft backdrop-blur">{day}</span>
                </div>
              )}
              {message.id === unreadMark && (
                <div className="my-3 flex items-center gap-3 px-6" role="separator">
                  <span className="h-px flex-1 bg-brand/30" />
                  <span className="rounded-full bg-brand-soft px-3 py-1 text-xs font-bold text-brand">{s.newMessages}</span>
                  <span className="h-px flex-1 bg-brand/30" />
                </div>
              )}
              <div
                data-reaction-anchor={canReact || undefined}
                className={clsx('relative flow-root', selectable && 'pointer-coarse:select-none [-webkit-touch-callout:none]', checked && 'bg-brand/15')}
                onPointerDown={(event) => {
                  if (!(event.target instanceof Element) || !event.currentTarget.contains(event.target)) return;
                  cancelPress();
                  suppressClick.current = false;
                  if (!selectable || selecting || event.pointerType === 'mouse' || !event.isPrimary || event.target.closest('[aria-haspopup="dialog"]')) return;
                  const { clientX: x, clientY: y } = event;
                  press.current = { x, y, timer: setTimeout(() => {
                    suppressClick.current = true;
                    toggleSelection(message);
                  }, 500) };
                }}
                onPointerMove={(event) => {
                  const start = press.current;
                  if (start && Math.hypot(event.clientX - start.x, event.clientY - start.y) > 10) cancelPress();
                }}
                onPointerUp={cancelPress}
                onPointerCancel={cancelPress}
                onPointerLeave={cancelPress}
                onContextMenu={(event) => {
                  if (selectable && (press.current || suppressClick.current)) event.preventDefault();
                }}
                onClickCapture={(event) => {
                  if (!suppressClick.current || event.detail === 0) return;
                  suppressClick.current = false;
                  event.preventDefault();
                  event.stopPropagation();
                }}
              >
                <div inert={selecting}>
                  <MessageBubble
                    message={message}
                    conversationId={conversationId}
                    isGroup={conversation.kind === 'group'}
                    firstOfRun={newDay || !sameRun(previous, message)}
                    lastOfRun={!sameRun(message, next)}
                    pinned={pinnedIds.has(message.id)}
                    canManagePins={canManagePins}
                    canModerate={isAdmin}
                    actions={actions}
                    highlighted={highlight === message.id}
                  />
                </div>
                {selecting && selectable && (
                  <button
                    type="button"
                    aria-pressed={checked}
                    aria-label={previewText(state, message, message.body, s)}
                    disabled={processingSelection}
                    onClick={() => toggleSelection(message)}
                    className="absolute inset-0 z-10 rounded-lg focus-visible:outline focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-brand"
                  />
                )}
                {canReact && (
                  <div role="group" aria-label={s.react} className={clsx('absolute z-30 flex max-w-[calc(100%-1.5rem)] flex-wrap rounded-3xl border border-border bg-surface p-1 shadow-float',
                    reactionsBelow ? 'top-full mt-1' : 'bottom-full mb-1', message.senderId === me ? 'right-3 sm:right-6' : 'left-3 sm:left-6')}>
                    {QUICK_REACTIONS.map((emoji) => (
                      <button key={emoji} type="button" aria-label={`${s.react} ${emoji}`} aria-pressed={myReaction === emoji} disabled={processingSelection}
                        onClick={() => { actions.react(message, myReaction === emoji ? null : emoji); clearSelection(); }}
                        className={clsx('grid size-10 place-items-center rounded-full text-xl hover:bg-surface-2', myReaction === emoji && 'bg-brand-soft')}>
                        {emoji}
                      </button>
                    ))}
                  </div>
                )}
              </div>
            </div>
          );
        })}
        {thread?.loaded && !items.length && (
          <div className="flex h-[60%] flex-col items-center justify-center text-center">
            <motion.span initial={{ scale: 0.5, rotate: -20 }} animate={{ scale: 1, rotate: 0 }} className="text-6xl">👋</motion.span>
            <p className="mt-4 font-semibold text-muted">{s.emptyThread}</p>
          </div>
        )}
        {typers.length > 0 && (
          <div className="mt-2 flex px-3 sm:px-6" aria-hidden>
            <div className="flex items-center gap-1 rounded-2xl rounded-bl-md bg-surface px-4 py-3 shadow-soft">
              {[0, 1, 2].map((dot) => (
                <motion.span key={dot} className="size-2 rounded-full bg-subtle" animate={{ y: [0, -4, 0], opacity: [0.5, 1, 0.5] }} transition={{ repeat: Infinity, duration: 0.9, delay: dot * 0.15 }} />
              ))}
            </div>
          </div>
        )}
      </div>

      <AnimatePresence>
        {showJump && (
          <motion.button
            initial={{ opacity: 0, scale: 0.8 }}
            animate={{ opacity: 1, scale: 1 }}
            exit={{ opacity: 0, scale: 0.8 }}
            onClick={() => {
              scrollIntent.current++;
              scroller.current?.scrollTo({ top: scroller.current.scrollHeight, behavior: 'smooth' });
            }}
            aria-label={locale === 'bn' ? 'সর্বশেষ বার্তায় যান' : 'Jump to latest message'}
            className="absolute right-6 bottom-24 z-20 inline-flex size-11 items-center justify-center rounded-full border border-border bg-surface text-muted shadow-float hover:text-text"
          >
            <ChevronDown className="size-5" />
            {conversation.unreadCount > 0 && <span className="bg-brand-gradient absolute -top-1.5 -right-1 inline-flex h-5 min-w-5 items-center justify-center rounded-full px-1 text-[0.7rem] font-bold text-on-brand">{conversation.unreadCount}</span>}
          </motion.button>
        )}
      </AnimatePresence>

      <div inert={selecting} className="shrink-0">
      <Composer
        conversationId={conversationId}
        replyTo={replyTo}
        editing={editing}
        disabledReason={disabledReason}
        onCancelReply={() => setReplyTo(null)}
        onCancelEdit={() => setEditing(null)}
        onSend={(text, preview) => {
          const reply = replyTo?.id;
          setReplyTo(null);
          atBottom.current = true;
          void engine.sendText(conversationId, text, reply, undefined, preview).catch(fail);
        }}
        dropped={dropped}
        onSendFiles={(files, caption, hd) => {
          const reply = replyTo?.id;
          setReplyTo(null);
          atBottom.current = true;
          void engine.sendFiles(conversationId, files, { caption, hd, replyToId: reply }).catch(fail);
        }}
        onSendVoice={(result) => {
          atBottom.current = true;
          void engine.sendFile(conversationId, result.blob, { voice: { durationMs: result.durationMs, waveform: result.waveform }, name: `voice-${Date.now()}.${result.blob.type.includes('mp4') ? 'm4a' : 'webm'}` }).catch(fail);
        }}
        onSendPoll={(poll) => {
          atBottom.current = true;
          return engine.sendPoll(conversationId, poll);
        }}
        onSaveEdit={(text, preview) => {
          const target = editing!;
          setEditing(null);
          if (text !== target.body?.text || preview === null) void engine.editText(conversationId, target.id, text, preview).catch(fail);
        }}
      />
      {editingPoll && <PollDialog key={editingPoll.id} open initial={editingPoll.body?.poll as PollBody}
        onClose={() => setEditingPoll(null)} onSave={(poll) => engine.editPoll(editingPoll, poll)} />}
      {sharing && <ShareMessageDialog attachments={sharing.attachments} text={sharing.text} onClose={() => setSharing(null)} />}
      </div>

      {/* Delete */}
      <MediaDialog conversationId={conversationId} open={mediaOpen} onClose={() => setMediaOpen(false)} />
      {conversation.kind === 'direct' && conversation.peerId && (
        <NewChatDialog
          open={newGroup}
          group={state.profiles[conversation.peerId] ? [state.profiles[conversation.peerId]!] : []}
          onClose={() => setNewGroup(false)}
          onOpened={(id) => router.push(`/app?c=${id}`, { scroll: false })}
        />
      )}
      <ChatPicker
        open={!!forwarding}
        title={locale === 'bn' ? 'ফরওয়ার্ড করুন' : 'Forward to'}
        onClose={() => setForwarding(null)}
        onPick={(targets) => {
          const messages = forwarding;
          if (!messages || processingSelection) return;
          setForwarding(null);
          void runOnMessages(messages, async (message) => { for (const target of targets) await engine.forwardMessage(target.id, message); })
            .then((ok) => {
              if (!ok) return;
              const one = targets.length === 1 ? conversationTitle(state, targets[0]!, s.you) : null;
              toast(locale === 'bn' ? (one ? `${one}-কে পাঠানো হয়েছে` : `${targets.length.toLocaleString('bn-BD')}টি চ্যাটে পাঠানো হয়েছে`) : (one ? `Sent to ${one}` : `Sent to ${targets.length} chats`), 'success');
            });
        }}
      />
      <Dialog open={bulkDelete && selecting} onClose={() => setBulkDelete(false)} title={selected.length === 1 ? s.deleteTitle : locale === 'bn' ? `${selected.length.toLocaleString('bn-BD')}টি বার্তা মুছবেন?` : `Delete ${selected.length} messages?`}>
        <div className="flex flex-col gap-2 px-5 pb-5">
          {canDeleteAllForEveryone && <Button variant="danger" block onClick={() => {
            setBulkDelete(false);
            void runOnMessages(selected, (message) => engine.deleteMessage(conversationId, message.id, 'everyone'));
          }}>{s.deleteForEveryone}</Button>}
          <Button variant="outline" block onClick={() => {
            setBulkDelete(false);
            void runOnMessages(selected, (message) => engine.deleteMessage(conversationId, message.id, 'me'));
          }}>{s.deleteForMe}</Button>
          <Button variant="ghost" block onClick={() => setBulkDelete(false)}>{s.cancel}</Button>
        </div>
      </Dialog>
      <Dialog open={!!deleting} onClose={() => setDeleting(null)} title={s.deleteTitle}>
        {deleting && (
          <div className="flex flex-col gap-2 px-5 pb-5">
            <p className="mb-2 line-clamp-3 rounded-2xl bg-surface-2 px-4 py-3 text-sm text-muted">{previewText(state, deleting, deleting.body, s)}</p>
            {!deleting.local && !deleting.deletedAt && (deleting.senderId === me ? Date.now() - new Date(deleting.createdAt).getTime() < DELETE_FOR_EVERYONE_WINDOW_MS : conversation.kind === 'group' && isAdmin && conversation.active) && (
              <Button variant="danger" block onClick={() => { void engine.deleteMessage(conversationId, deleting.id, 'everyone').catch(fail); setDeleting(null); }}>
                {s.deleteForEveryone}
              </Button>
            )}
            <Button
              variant="outline"
              block
              onClick={() => {
                if (deleting.local) engine.discardFailed(deleting);
                else void engine.deleteMessage(conversationId, deleting.id, 'me').then(() => toast(s.messageDeleted, 'success')).catch(fail);
                setDeleting(null);
              }}
            >
              {s.deleteForMe}
            </Button>
            <Button variant="ghost" block onClick={() => setDeleting(null)}>
              {s.cancel}
            </Button>
          </div>
        )}
      </Dialog>

      {/* Delete chat */}
      <Dialog open={deletingChat} onClose={() => setDeletingChat(false)} title={s.deleteChatConfirm}>
        <div className="flex gap-2 px-5 pb-5">
          <Button variant="outline" className="flex-1" onClick={() => setDeletingChat(false)}>
            {s.cancel}
          </Button>
          <Button
            variant="danger"
            className="flex-1"
            onClick={() => {
              setDeletingChat(false);
              void engine.deleteConversation(conversationId).then(onBack).catch(fail);
            }}
          >
            {s.deleteChat}
          </Button>
        </div>
      </Dialog>

      {/* Message info */}
      <Dialog open={!!info} onClose={() => setInfo(null)} title={s.info}>
        {info && (
          <div className="space-y-4 px-5 pb-6">
            <p className="rounded-2xl bg-brand-soft px-4 py-3 text-sm">{previewText(state, info.message, info.message.body, s)}</p>
            {[
              { label: s.readBy, ids: info.readBy, tone: 'text-sky-500' },
              { label: s.deliveredTo, ids: info.deliveredTo, tone: 'text-muted' },
            ].map((group) => (
              <div key={group.label}>
                <h3 className={clsx('mb-2 text-sm font-bold', group.tone)}>{group.label}</h3>
                {group.ids.length ? (
                  <ul className="space-y-2">
                    {group.ids.map((id) => (
                      <li key={id} className="flex items-center gap-3">
                        <Avatar name={nameOf(state, id)} src={state.profiles[id]?.avatarUrl} size={36} />
                        <span className="font-medium">{nameOf(state, id)}</span>
                      </li>
                    ))}
                  </ul>
                ) : (
                  <p className="text-sm text-subtle">-</p>
                )}
              </div>
            ))}
          </div>
        )}
      </Dialog>
    </section>
  );
}
