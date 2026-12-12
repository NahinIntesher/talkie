'use client';

import { useEffect, useMemo, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { BarChart3, Camera, FileText, Image as ImageIcon, Link2, Loader2, Paperclip, Pencil, Reply, SendHorizontal, Smile, Users, X } from 'lucide-react';
import { findMentions, mentionLabel, previewUrl, readLinkPreview, type LinkPreview, type PollBody } from '@talkie/contracts';
import { Menu } from '@/components/ui/overlay';
import { Avatar } from '@/components/ui/primitives';
import { AttachDialog, CameraDialog, MicButton, PollDialog, validFiles, VoiceRecorder, type RecordingMode } from './compose-extras';
import { useI18n } from '@/lib/i18n';
import { nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { chatStrings } from '@/lib/chat/strings';
import { setTyping } from '@/lib/chat/engine';
import { useToast } from '@/components/ui/toast';
import { previewText } from './text';
import { EmojiPicker } from './emoji-picker';
import { drafts } from '@/lib/chat/drafts';
import { stopVoice } from '@/lib/chat/voice-playback';
import { groupMentionAliases } from '@/lib/chat/mentions';
import { createLinkPreview } from '@/lib/chat/link-preview';

const composerText = 'px-1 py-1.5 text-[0.97rem] font-normal leading-6 [letter-spacing:normal]';
const mentionQuery = /(?:^|[\s(])@([^\s@]{0,40})$/u;

/**
 * Unsent text per chat, kept while the tab is open, including when switching chats (the composer is recreated per
 * chat). Memory only: drafts of end-to-end encrypted chats are never written to disk.
 */

export function Composer({
  conversationId,
  replyTo,
  editing,
  disabledReason,
  onCancelReply,
  onCancelEdit,
  onSend,
  onSaveEdit,
  onSendFiles,
  onSendVoice,
  onSendPoll,
  dropped,
}: {
  conversationId: string;
  replyTo: ChatMessage | null;
  editing: ChatMessage | null;
  disabledReason: string | null;
  onCancelReply: () => void;
  onCancelEdit: () => void;
  onSend: (text: string, preview?: LinkPreview | null) => void;
  onSaveEdit: (text: string, preview?: LinkPreview | null) => void;
  onSendFiles: (files: File[], caption: string, hd: boolean) => void;
  onSendVoice: (result: { blob: Blob; durationMs: number; waveform: number[] }) => void;
  onSendPoll: (poll: PollBody) => Promise<void>;
  /** Files dropped onto the conversation. */
  dropped: File[];
}) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const toast = useToast();
  const state = useChat();
  const [text, setText] = useState('');
  const [link, setLink] = useState<{ url: string; preview?: LinkPreview; loading: boolean }>();
  const [dismissedLink, setDismissedLink] = useState<string>();
  const url = !disabledReason && text.length <= 24_000 ? previewUrl(text) : undefined;
  const existingPreview = url && editing ? readLinkPreview(editing.body?.linkPreview, url) : undefined;
  const composedPreview = url && dismissedLink === url ? null : existingPreview ?? (link?.url === url ? link?.preview : undefined);
  useEffect(() => { setDismissedLink(undefined); }, [url, conversationId]);
  useEffect(() => {
    if (!url || dismissedLink === url || existingPreview) return;
    const abort = new AbortController();
    const timer = setTimeout(() => {
      setLink({ url, loading: true });
      void createLinkPreview(url, abort.signal).then((preview) => {
        if (!abort.signal.aborted) setLink({ url, preview, loading: false });
      });
    }, 360);
    return () => { clearTimeout(timer); abort.abort(); };
  }, [url, dismissedLink, conversationId, editing?.id, Boolean(existingPreview)]);
  const [emoji, setEmoji] = useState(false);
  const [recording, setRecording] = useState<RecordingMode | null>(null);
  const press = useRef<{ id: number; x: number; y: number; timer: ReturnType<typeof setTimeout>; held: boolean } | null>(null);
  useEffect(() => {
    const clearPress = () => {
      const current = press.current;
      if (current) clearTimeout(current.timer);
      press.current = null;
    };
    const move = (event: PointerEvent) => {
      const current = press.current;
      if (!current || current.id !== event.pointerId) return;
      const dx = event.clientX - current.x, dy = event.clientY - current.y;
      if (!current.held) {
        if (Math.abs(dx) > 24 || Math.abs(dy) > 24) clearPress();
      } else if (dx < -72 || dy < -66) {
        clearPress();
        setRecording(dx < -72 ? 'cancel' : 'hands-free');
      }
    };
    const finish = (event: PointerEvent) => {
      const current = press.current;
      if (!current || current.id !== event.pointerId) return;
      clearPress();
      if (event.type === 'pointercancel') {
        if (current.held) setRecording('cancel');
      } else {
        if (!current.held) stopVoice(conversationId);
        setRecording(current.held ? 'send' : 'hands-free');
      }
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', finish);
    window.addEventListener('pointercancel', finish);
    return () => {
      clearPress();
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', finish);
      window.removeEventListener('pointercancel', finish);
    };
  }, [conversationId]);
  const [files, setFiles] = useState<File[]>([]);
  const [pollOpen, setPollOpen] = useState(false);
  const [cameraOpen, setCameraOpen] = useState(false);
  const mediaInput = useRef<HTMLInputElement>(null);
  const docInput = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (dropped.length) setFiles(validFiles(dropped, s, toast));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [dropped]);
  const input = useRef<HTMLTextAreaElement>(null);
  const mirror = useRef<HTMLDivElement>(null);
  const [composing, setComposing] = useState(false);

  // Each conversation keeps its own unsent draft.
  useEffect(() => {
    setText(drafts.get(conversationId) ?? '');
    setEmoji(false);
    input.current?.focus();
  }, [conversationId]);

  useEffect(() => {
    if (editing) {
      setText(editing.body?.text ?? '');
      input.current?.focus();
    }
  }, [editing]);

  useEffect(() => {
    if (replyTo) input.current?.focus();
  }, [replyTo]);

  // Auto-grow up to six lines.
  useEffect(() => {
    const el = input.current;
    if (!el) return;
    el.style.height = 'auto';
    el.style.height = `${Math.min(el.scrollHeight, 168)}px`;
  }, [text]);

  const [caret, setCaret] = useState(0);
  const [mentionIndex, setMentionIndex] = useState(0);
  const members = state.members[conversationId];
  const isGroup = state.conversations[conversationId]?.kind === 'group';
  const aliases = useMemo(() => groupMentionAliases(state, conversationId), [conversationId, isGroup, members, state.profiles]);
  const highlights = useMemo(() => findMentions(text, aliases), [text, aliases]);
  const mentions = useMemo(() => {
    if (!isGroup || emoji || composing) return [];
    const match = mentionQuery.exec(text.slice(0, caret));
    if (!match) return [];
    const query = match[1]!.toLowerCase();
    const people = (members ?? []).flatMap((member) => {
      const profile = state.profiles[member.userId];
      return member.userId !== state.me?.userId && profile && mentionLabel(profile, aliases) &&
        [profile.displayName, profile.nickname, profile.username].some((name) => name?.toLowerCase().includes(query)) ? [member.userId] : [];
    });
    return ('all'.startsWith(query) ? ['all', ...people] : people).slice(0, 6);
  }, [isGroup, members, emoji, composing, text, caret, state.me?.userId, state.profiles, aliases]);
  const pickMention = (userId: string) => {
    const before = text.slice(0, caret);
    if (!mentionQuery.test(before)) return;
    const at = before.lastIndexOf('@');
    const profile = state.profiles[userId];
    const name = userId === 'all' ? 'all' : profile ? mentionLabel(profile, aliases) : '';
    if (!name) return;
    const head = `${before.slice(0, at)}@${name} `;
    update(head + text.slice(caret));
    setCaret(head.length);
    requestAnimationFrame(() => {
      input.current?.focus();
      input.current?.setSelectionRange(head.length, head.length);
    });
  };

  const update = (value: string) => {
    setText(value);
    setMentionIndex(0);
    if (!editing) drafts.set(conversationId, value);
    setTyping(conversationId, value.trim().length > 0);
  };

  const submit = () => {
    const value = text.trim();
    if (!value) return;
    if (value.length > 65_000) return toast(locale === 'bn' ? 'মেসেজটি অনেক বড়।' : 'This message is too long.', 'error');
    if (editing) onSaveEdit(value, composedPreview);
    else onSend(value, composedPreview);
    setText('');
    drafts.delete(conversationId);
    setTyping(conversationId, false);
    setEmoji(false);
  };

  if (disabledReason)
    return <div className="border-t border-border bg-surface px-6 py-4 text-center text-sm font-medium text-muted">{disabledReason}</div>;

  const banner = editing ?? replyTo;
  return (
    <div className="relative border-t border-border bg-surface/95 px-3 pt-2 pb-[max(0.6rem,env(safe-area-inset-bottom))] backdrop-blur sm:px-4">
      <AnimatePresence>
        {banner && (
          <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: 'auto', opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
            <div className="mb-2 flex items-center gap-3 rounded-2xl bg-surface-2 py-2 pr-2 pl-3">
              <span className="text-brand">{editing ? <Pencil className="size-4" /> : <Reply className="size-4" />}</span>
              <div className="min-w-0 flex-1 border-l-2 border-brand pl-3">
                <p className="text-xs font-medium text-brand">{editing ? s.editing : s.replyingTo.replace('{name}', nameOf(state, banner.senderId, s.you))}</p>
                <p className="truncate text-sm text-muted">{previewText(state, banner, banner.body, s)}</p>
              </div>
              <button
                onClick={() => {
                  if (editing) {
                    onCancelEdit();
                    setText(drafts.get(conversationId) ?? '');
                  } else onCancelReply();
                }}
                aria-label={s.cancel}
                className="inline-flex size-8 items-center justify-center rounded-full text-muted hover:bg-surface-3"
              >
                <X className="size-4" />
              </button>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
      {url && composedPreview !== null && !recording && (composedPreview || (link?.url === url && link.loading)) && (
        <div className="mb-2 flex min-h-14 items-center gap-3 overflow-hidden rounded-xl bg-surface-2 pr-1.5" aria-label={locale === 'bn' ? 'লিংক প্রিভিউ' : 'Link preview'}>
          <div className="grid size-14 shrink-0 place-items-center overflow-hidden bg-surface-3 text-muted" aria-hidden>
            {composedPreview?.thumbnail ? <img src={composedPreview.thumbnail} alt="" className="size-full object-cover" />
              : composedPreview ? <Link2 className="size-5" /> : <Loader2 className="size-5 animate-spin motion-reduce:animate-none" />}
          </div>
          <div className="min-w-0 flex-1 py-2">
            <p className="truncate text-sm font-semibold">{composedPreview?.title ?? (locale === 'bn' ? 'প্রিভিউ লোড হচ্ছে' : 'Loading preview')}</p>
            <p className="mt-0.5 truncate text-xs text-muted" dir="ltr">{new URL(url).hostname.replace(/^www\./, '')}</p>
          </div>
          <button type="button" onClick={() => setDismissedLink(url)} className="grid size-10 shrink-0 place-items-center rounded-full text-muted hover:bg-surface-3"
            aria-label={locale === 'bn' ? 'লিংক প্রিভিউ সরান' : 'Remove link preview'}><X className="size-4" /></button>
        </div>
      )}

      <AnimatePresence>
        {!!mentions.length && (
          <motion.div
            initial={{ opacity: 0, y: 8 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 8 }}
            role="listbox"
            className="glass absolute right-3 bottom-full left-3 z-20 mb-2 max-h-64 overflow-y-auto rounded-3xl border border-border p-1.5 shadow-float sm:right-auto sm:w-80"
          >
            {mentions.map((userId, index) => (
              <button
                key={userId}
                role="option"
                aria-selected={index === mentionIndex}
                onMouseDown={(event) => event.preventDefault()}
                onClick={() => pickMention(userId)}
                className={clsx('flex w-full items-center gap-3 rounded-2xl px-2.5 py-2 text-left transition-colors', index === mentionIndex ? 'bg-surface-2' : 'hover:bg-surface-2')}
              >
                {userId === 'all'
                  ? <span className="grid size-[34px] shrink-0 place-items-center text-brand"><Users className="size-5" aria-hidden /></span>
                  : <Avatar name={nameOf(state, userId)} src={state.profiles[userId]?.avatarUrl} size={34} />}
                <span className="min-w-0">
                  <span className="block truncate text-sm font-normal">{userId === 'all' ? '@all' : nameOf(state, userId)}</span>
                  {state.profiles[userId]?.username && <span className="block truncate text-xs text-muted">@{state.profiles[userId]!.username}</span>}
                </span>
              </button>
            ))}
          </motion.div>
        )}
      </AnimatePresence>

      <AnimatePresence>
        {emoji && (
          <motion.div
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 10 }}
            className="glass absolute right-3 bottom-full left-3 z-20 mb-2 rounded-3xl border border-border p-3 shadow-float sm:right-auto sm:w-96"
          >
            <EmojiPicker
              onPick={(char) => {
                const el = input.current;
                const from = el?.selectionStart ?? text.length;
                const to = el?.selectionEnd ?? text.length;
                update(text.slice(0, from) + char + text.slice(to));
                requestAnimationFrame(() => {
                  el?.focus();
                  el?.setSelectionRange(from + char.length, from + char.length);
                });
              }}
            />
          </motion.div>
        )}
      </AnimatePresence>

      <input
        ref={mediaInput}
        type="file"
        accept="image/*,video/*"
        multiple
        hidden
        onChange={(event) => {
          setFiles(validFiles([...(event.target.files ?? [])], s, toast));
          event.target.value = '';
        }}
      />
      <input
        ref={docInput}
        type="file"
        multiple
        hidden
        onChange={(event) => {
          setFiles(validFiles([...(event.target.files ?? [])], s, toast));
          event.target.value = '';
        }}
      />
      <div className="flex items-end gap-2">
        {recording ? (
          <VoiceRecorder
            mode={recording}
            onCancel={() => setRecording(null)}
            onSend={(result) => {
              setRecording(null);
              onSendVoice(result);
            }}
          />
        ) : (
          <>
            <div className="flex min-h-12 min-w-0 flex-1 items-center gap-1 rounded-[1.5rem] border border-border bg-surface-2 px-2 py-1.5 transition focus-within:border-transparent focus-within:bg-surface focus-within:ring-1 focus-within:ring-[var(--ring-field)]">
              <button onClick={() => setEmoji((v) => !v)} aria-label="Emoji" aria-pressed={emoji} className={clsx('inline-flex size-9 shrink-0 items-center justify-center rounded-full transition-colors', emoji ? 'text-brand' : 'text-muted hover:text-text')}>
                <Smile className="size-[1.35rem]" />
              </button>
              <div className="relative min-w-0 flex-1">
              {!!highlights.length && <div ref={mirror} aria-hidden="true" dir="auto"
                className={clsx('pointer-events-none absolute inset-0 overflow-hidden whitespace-pre-wrap [overflow-wrap:break-word]', composerText)}>
                {highlights.map((part, index) => <span key={part.start}>
                  {text.slice(highlights[index - 1]?.end ?? 0, part.start)}
                  <span className="text-[light-dark(#693d00,#ffe08a)] [-webkit-text-stroke:0.45px_currentColor]">{text.slice(part.start, part.end)}</span>
                </span>)}
                {text.slice(highlights.at(-1)?.end)}{text.endsWith('\n') ? '\u200b' : ''}
              </div>}
              <textarea
                ref={input}
                dir="auto"
                rows={1}
                value={text}
                onChange={(event) => {
                  update(event.target.value);
                  setCaret(event.target.selectionStart ?? event.target.value.length);
                }}
                onSelect={(event) => setCaret(event.currentTarget.selectionStart ?? 0)}
                onCompositionStart={() => setComposing(true)}
                onCompositionEnd={() => setComposing(false)}
                onScroll={(event) => { if (mirror.current) mirror.current.scrollTop = event.currentTarget.scrollTop; }}
                onPaste={(event) => {
                  const pasted = [...event.clipboardData.files];
                  if (pasted.length) {
                    event.preventDefault();
                    setFiles(validFiles(pasted, s, toast));
                  }
                }}
                onKeyDown={(event) => {
                  if (mentions.length && (event.key === 'ArrowDown' || event.key === 'ArrowUp')) {
                    event.preventDefault();
                    setMentionIndex((i) => (i + (event.key === 'ArrowDown' ? 1 : mentions.length - 1)) % mentions.length);
                    return;
                  }
                  if (mentions.length && (event.key === 'Enter' || event.key === 'Tab') && !event.shiftKey && !event.nativeEvent.isComposing) {
                    event.preventDefault();
                    pickMention(mentions[Math.min(mentionIndex, mentions.length - 1)]!);
                    return;
                  }
                  if (event.key === 'Enter' && !event.shiftKey && !event.nativeEvent.isComposing) {
                    event.preventDefault();
                    submit();
                  } else if (event.key === 'Escape') {
                    if (editing) onCancelEdit();
                    else if (replyTo) onCancelReply();
                  } else if (event.key === 'ArrowUp' && !text) {
                    const mine = [...(state.threads[conversationId]?.items ?? [])].reverse().find((m) => m.senderId === state.me?.userId && m.body?.text && !m.deletedAt && !m.local);
                    if (mine) document.getElementById(`m-${mine.id}`)?.scrollIntoView({ block: 'center' });
                  }
                }}
                placeholder={s.message}
                aria-label={s.message}
                className={clsx('relative block max-h-42 min-h-9 w-full resize-none bg-transparent outline-none placeholder:text-subtle [scrollbar-width:none]',
                  composerText, !!highlights.length && 'text-transparent caret-[var(--text)]')}
              />
              </div>
              {!editing && (
                <div className="shrink-0 [&>div>div[role=menu]]:top-auto [&>div>div[role=menu]]:bottom-full [&>div>div[role=menu]]:mb-2">
                  <Menu
                    label={s.attach}
                    trigger={(props) => (
                      <button {...props} type="button" aria-label={s.attach} className="inline-flex size-9 items-center justify-center rounded-full text-muted transition-colors hover:text-text">
                        <Paperclip className="size-5 -rotate-45" />
                      </button>
                    )}
                    items={[
                      { label: s.gallery, icon: <ImageIcon className="text-amber-500" />, onSelect: () => mediaInput.current?.click() },
                      { label: s.camera, icon: <Camera className="text-pink-500" />, onSelect: () => setCameraOpen(true) },
                      { label: s.poll, icon: <BarChart3 className="text-emerald-500" />, onSelect: () => setPollOpen(true) },
                      { label: s.document, icon: <FileText className="text-sky-500" />, onSelect: () => docInput.current?.click() },
                    ]}
                  />
                </div>
              )}
            </div>
            {text.trim() || editing ? (
              <motion.button
                whileTap={{ scale: 0.9 }}
                onClick={submit}
                disabled={!text.trim()}
                aria-label={editing ? s.edit : s.send}
                className="bg-brand-gradient inline-flex size-12 shrink-0 items-center justify-center rounded-full text-on-brand shadow-[0_10px_24px_-10px_var(--brand)] transition-opacity disabled:opacity-45"
              >
                <SendHorizontal className="size-5" />
              </motion.button>
            ) : (
              <MicButton label={s.voice} onClick={() => {
                stopVoice(conversationId);
                setRecording('hands-free');
              }} onPointerDown={(event) => {
                if (!event.isPrimary || event.button !== 0 || press.current) return;
                press.current = {
                  id: event.pointerId, x: event.clientX, y: event.clientY, held: false,
                  timer: setTimeout(() => {
                    if (!press.current) return;
                    press.current.held = true;
                    stopVoice(conversationId);
                    setRecording('held');
                  }, 450),
                };
              }} />
            )}
          </>
        )}
      </div>
      {cameraOpen && <CameraDialog
        onClose={() => setCameraOpen(false)}
        onCapture={(file) => {
          setCameraOpen(false);
          setFiles(validFiles([file], s, toast));
        }}
      />}
      <AttachDialog
        files={files}
        onClose={() => setFiles([])}
        onSend={(list, caption, hd) => {
          setFiles([]);
          onSendFiles(list, caption, hd);
        }}
      />
      <PollDialog
        open={pollOpen}
        onClose={() => setPollOpen(false)}
        onSave={onSendPoll}
      />
    </div>
  );
}
