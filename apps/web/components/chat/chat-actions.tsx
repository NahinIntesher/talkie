'use client';

import { useCallback, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import {
  Archive,
  ArchiveRestore,
  Ban,
  Bell,
  BellOff,
  CheckSquare,
  Eraser,
  Info,
  ListChecks,
  LogOut,
  Mail,
  MailOpen,
  Pin,
  PinOff,
  Trash2,
} from 'lucide-react';
import { Button } from '@/components/ui/primitives';
import { Dialog } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { useI18n } from '@/lib/i18n';
import { conversationTitle, useChat } from '@/lib/chat/store';
import * as engine from '@/lib/chat/engine';

const copy = {
  en: {
    pin: 'Pin chat',
    unpin: 'Unpin chat',
    mute: 'Mute notifications',
    unmute: 'Unmute',
    archive: 'Archive chat',
    unarchive: 'Unarchive',
    read: 'Mark as read',
    unread: 'Mark as unread',
    select: 'Select chats',
    selectAll: 'Select all',
    info: 'Contact info',
    groupInfo: 'Group info',
    block: 'Block',
    unblock: 'Unblock',
    clear: 'Clear chat',
    exit: 'Exit group',
    delete: 'Delete chat',
    cancel: 'Cancel',
    pinLimit: 'You can only pin up to 3 chats',
    muteFor: 'Mute notifications',
    hours8: '8 hours',
    week: '1 week',
    always: 'Always',
    archived: (n: number) => `${n} chat${n === 1 ? '' : 's'} archived`,
    unarchived: (n: number) => `${n} chat${n === 1 ? '' : 's'} unarchived`,
    undo: 'Undo',
    blockTitle: (name: string) => `Block ${name}?`,
    clearTitle: (n: number) => (n === 1 ? 'Clear this chat?' : `Clear ${n} chats?`),
    deleteTitle: (n: number) => (n === 1 ? 'Delete this chat?' : `Delete ${n} chats?`),
    exitTitle: 'Exit this group?',
    error: 'Something went wrong.',
    more: 'More',
  },
  bn: {
    pin: 'চ্যাট পিন করুন',
    unpin: 'পিন সরান',
    mute: 'নোটিফিকেশন মিউট করুন',
    unmute: 'আনমিউট',
    archive: 'আর্কাইভ করুন',
    unarchive: 'আর্কাইভ থেকে সরান',
    read: 'পঠিত চিহ্নিত করুন',
    unread: 'অপঠিত চিহ্নিত করুন',
    select: 'চ্যাট নির্বাচন করুন',
    selectAll: 'সব নির্বাচন করুন',
    info: 'কন্টাক্টের তথ্য',
    groupInfo: 'গ্রুপের তথ্য',
    block: 'ব্লক করুন',
    unblock: 'আনব্লক করুন',
    clear: 'চ্যাট খালি করুন',
    exit: 'গ্রুপ থেকে বের হন',
    delete: 'চ্যাট মুছুন',
    cancel: 'বাতিল',
    pinLimit: 'সর্বোচ্চ ৩টি চ্যাট পিন করা যায়',
    muteFor: 'নোটিফিকেশন মিউট করুন',
    hours8: '৮ ঘণ্টা',
    week: '১ সপ্তাহ',
    always: 'সবসময়',
    archived: (n: number) => `${n}টি চ্যাট আর্কাইভ হয়েছে`,
    unarchived: (n: number) => `${n}টি চ্যাট আর্কাইভ থেকে সরানো হয়েছে`,
    undo: 'ফিরিয়ে আনুন',
    blockTitle: (name: string) => `${name}-কে ব্লক করবেন?`,
    clearTitle: (n: number) => (n === 1 ? 'চ্যাটের মেসেজ মুছবেন?' : `${n}টি চ্যাটের মেসেজ মুছবেন?`),
    deleteTitle: (n: number) => (n === 1 ? 'চ্যাটটি মুছবেন?' : `${n}টি চ্যাট মুছবেন?`),
    exitTitle: 'গ্রুপ থেকে বের হবেন?',
    error: 'কিছু একটা সমস্যা হয়েছে।',
    more: 'আরও',
  },
};

export interface ActionItem {
  key: string;
  label: string;
  icon: ReactNode;
  onSelect: () => void;
  danger?: boolean;
}

type Confirm = { title: string; action: string; run: () => Promise<unknown> } | null;

/**
 * WhatsApp-style actions on chats in the list, for one chat (right-click / hover menu) or several (selection).
 * Returns the menu items and the dialogs they open.
 */
export function useChatActions({ onSelectMode, onInfo, onDone }: { onSelectMode?: (id: string) => void; onInfo?: (id: string) => void; onDone?: () => void }) {
  const { locale } = useI18n();
  const t = copy[locale];
  const toast = useToast();
  const [confirm, setConfirm] = useState<Confirm>(null);
  const [muting, setMuting] = useState<string[] | null>(null);
  const [busy, setBusy] = useState(false);

  const run = useCallback(
    async (work: () => Promise<unknown>) => {
      try {
        await work();
      } catch {
        toast(t.error, 'error');
      }
    },
    [t, toast],
  );

  const items = useCallback(
    (ids: string[], { all }: { all?: string[] } = {}): ActionItem[] => {
      const state = useChat.getState();
      const picked = ids.map((id) => state.conversations[id]).filter((c): c is NonNullable<typeof c> => !!c);
      if (!picked.length) return [];
      const one = picked.length === 1 ? picked[0]! : null;
      const now = Date.now();
      const isMuted = (c: (typeof picked)[number]) => !!c.mutedUntil && Date.parse(c.mutedUntil) > now;
      const allPinned = picked.every((c) => c.pinned);
      const allMuted = picked.every(isMuted);
      const allArchived = picked.every((c) => c.archived);
      const anyUnread = picked.some((c) => c.unreadCount > 0 || c.markedUnread);
      const peer = one?.peerId ? state.profiles[one.peerId] : undefined;
      const canDelete = picked.every((c) => c.kind !== 'group' || !c.active);
      const done = () => onDone?.();
      const list: Array<ActionItem | false> = [
        !allArchived && {
          key: 'pin',
          label: allPinned ? t.unpin : t.pin,
          icon: allPinned ? <PinOff /> : <Pin />,
          onSelect: () => {
            if (!allPinned) {
              const pinned = Object.values(state.conversations).filter((c) => c.pinned && !c.archived).length;
              if (pinned + picked.filter((c) => !c.pinned).length > 3) return toast(t.pinLimit, 'info');
            }
            done();
            void run(() => Promise.all(picked.filter((c) => c.pinned === allPinned).map((c) => engine.updateSettings(c.id, { pinned: !allPinned }))));
          },
        },
        {
          key: 'mute',
          label: allMuted ? t.unmute : t.mute,
          icon: allMuted ? <Bell /> : <BellOff />,
          onSelect: () => {
            if (allMuted) {
              done();
              void run(() => Promise.all(picked.map((c) => engine.updateSettings(c.id, { mutedUntil: null }))));
            } else setMuting(picked.map((c) => c.id));
          },
        },
        {
          key: 'archive',
          label: allArchived ? t.unarchive : t.archive,
          icon: allArchived ? <ArchiveRestore /> : <Archive />,
          onSelect: () => {
            const archive = !allArchived;
            const targets = picked.map((c) => c.id);
            done();
            void run(async () => {
              await Promise.all(targets.map((id) => engine.updateSettings(id, { archived: archive })));
              toast((archive ? t.archived : t.unarchived)(targets.length), 'success', {
                label: t.undo,
                onClick: () => void run(() => Promise.all(targets.map((id) => engine.updateSettings(id, { archived: !archive })))),
              });
            });
          },
        },
        {
          key: 'read',
          label: anyUnread ? t.read : t.unread,
          icon: anyUnread ? <MailOpen /> : <Mail />,
          onSelect: () => {
            done();
            void run(() => Promise.all(picked.map((c) => (anyUnread ? engine.markConversationRead(c.id) : engine.updateSettings(c.id, { markedUnread: true })))));
          },
        },
        !!onSelectMode && !!one && { key: 'select', label: t.select, icon: <CheckSquare />, onSelect: () => onSelectMode(one.id) },
        !!all && all.length > picked.length && { key: 'all', label: t.selectAll, icon: <ListChecks />, onSelect: () => onSelectMode?.('*') },
        !!onInfo && !!one && { key: 'info', label: one.kind === 'group' ? t.groupInfo : t.info, icon: <Info />, onSelect: () => (done(), onInfo(one.id)) },
        !!one && one.kind !== 'group' && !!peer && peer.id !== state.me?.userId && {
          key: 'block',
          label: peer.blockedByMe ? t.unblock : t.block,
          icon: <Ban />,
          danger: !peer.blockedByMe,
          onSelect: () => {
            const work = async () => {
              await engine.setBlocked(peer.id, !peer.blockedByMe);
              done();
            };
            if (peer.blockedByMe) void run(work);
            else setConfirm({ title: t.blockTitle(conversationTitle(state, one)), action: t.block, run: work });
          },
        },
        {
          key: 'clear',
          label: t.clear,
          icon: <Eraser />,
          onSelect: () =>
            setConfirm({
              title: t.clearTitle(picked.length),
              action: t.clear,
              run: async () => {
                await Promise.all(picked.map((c) => engine.clearConversation(c.id)));
                done();
              },
            }),
        },
        !!one && one.kind === 'group' && one.active && {
          key: 'exit',
          label: t.exit,
          icon: <LogOut />,
          danger: true,
          onSelect: () =>
            setConfirm({
              title: t.exitTitle,
              action: t.exit,
              run: async () => {
                await engine.exitGroup(one.id);
                done();
              },
            }),
        },
        canDelete && {
          key: 'delete',
          label: t.delete,
          icon: <Trash2 />,
          danger: true,
          onSelect: () =>
            setConfirm({
              title: t.deleteTitle(picked.length),
              action: t.delete,
              run: async () => {
                await Promise.all(picked.map((c) => engine.deleteConversation(c.id)));
                done();
              },
            }),
        },
      ];
      return list.filter((item): item is ActionItem => !!item);
    },
    [onDone, onInfo, onSelectMode, run, t, toast],
  );

  const dialogs = (
    <>
      <Dialog open={!!confirm} onClose={() => setConfirm(null)} title={confirm?.title ?? ''}>
        <div className="flex gap-3 px-5 pt-2 pb-5">
          <Button variant="secondary" className="flex-1" onClick={() => setConfirm(null)}>
            {t.cancel}
          </Button>
          <Button
            variant="danger"
            className="flex-1"
            loading={busy}
            onClick={async () => {
              if (!confirm) return;
              setBusy(true);
              await run(confirm.run);
              setBusy(false);
              setConfirm(null);
            }}
          >
            {confirm?.action}
          </Button>
        </div>
      </Dialog>
      <Dialog open={!!muting} onClose={() => setMuting(null)} title={t.muteFor}>
        <div className="space-y-1 px-3 pb-4">
          {(
            [
              [t.hours8, 8 * 3600_000],
              [t.week, 7 * 86_400_000],
              [t.always, 3650 * 86_400_000],
            ] as const
          ).map(([label, ms]) => (
            <button
              key={label}
              onClick={() => {
                const targets = muting ?? [];
                setMuting(null);
                onDone?.();
                const until = new Date(Date.now() + ms).toISOString();
                void run(() => Promise.all(targets.map((id) => engine.updateSettings(id, { mutedUntil: until }))));
              }}
              className="flex w-full items-center gap-3 rounded-2xl px-3 py-3 text-left font-semibold transition-colors hover:bg-surface-2"
            >
              <BellOff className="size-5 text-muted" aria-hidden />
              {label}
            </button>
          ))}
        </div>
      </Dialog>
    </>
  );

  return { items, dialogs, moreLabel: t.more };
}

/** A context menu at the pointer (right-click), kept inside the window. */
export function FloatingMenu({ at, items, onClose, label }: { at: { x: number; y: number } | null; items: ActionItem[]; onClose: () => void; label: string }) {
  const box = useRef<HTMLDivElement>(null);
  const [position, setPosition] = useState<{ left: number; top: number } | null>(null);

  useLayoutEffect(() => {
    if (!at || !box.current) return setPosition(null);
    const { width, height } = box.current.getBoundingClientRect();
    setPosition({
      left: Math.max(8, Math.min(at.x, window.innerWidth - width - 8)),
      top: Math.max(8, Math.min(at.y, window.innerHeight - height - 8)),
    });
  }, [at]);

  useEffect(() => {
    if (!at) return;
    const onDown = (event: MouseEvent) => !box.current?.contains(event.target as Node) && onClose();
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
      const buttons = [...(box.current?.querySelectorAll<HTMLButtonElement>('[role="menuitem"]') ?? [])];
      const index = buttons.indexOf(document.activeElement as HTMLButtonElement);
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        buttons[(index + 1) % buttons.length]?.focus();
      } else if (event.key === 'ArrowUp') {
        event.preventDefault();
        buttons[(index - 1 + buttons.length) % buttons.length]?.focus();
      }
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    window.addEventListener('resize', onClose);
    window.addEventListener('blur', onClose);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey);
      window.removeEventListener('resize', onClose);
      window.removeEventListener('blur', onClose);
    };
  }, [at, onClose]);

  if (typeof document === 'undefined') return null;
  return createPortal(
    <AnimatePresence>
      {at && (
        <motion.div
          ref={box}
          role="menu"
          aria-label={label}
          initial={{ opacity: 0, scale: 0.96 }}
          animate={{ opacity: 1, scale: 1 }}
          // Gone at once on close, so a quick next click never lands on a fading item.
          exit={{ opacity: 0, transition: { duration: 0 } }}
          transition={{ duration: 0.12 }}
          style={{ left: position?.left ?? at.x, top: position?.top ?? at.y, visibility: position ? 'visible' : 'hidden' }}
          className="fixed z-[80] min-w-56 origin-top-left overflow-hidden rounded-2xl border border-border bg-surface p-1.5 shadow-float"
          onContextMenu={(event) => event.preventDefault()}
        >
          {items.map((item, index) => (
            <button
              key={item.key}
              role="menuitem"
              autoFocus={index === 0}
              onClick={() => {
                onClose();
                item.onSelect();
              }}
              className={clsx(
                'flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left text-sm font-medium outline-none transition-colors',
                item.danger ? 'text-danger hover:bg-danger-soft focus:bg-danger-soft' : 'hover:bg-surface-2 focus:bg-surface-2',
              )}
            >
              <span className={clsx('[&>svg]:size-[1.05rem]', item.danger ? 'text-danger' : 'text-muted')}>{item.icon}</span>
              {item.label}
            </button>
          ))}
        </motion.div>
      )}
    </AnimatePresence>,
    document.body,
  );
}
