'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { Check, Download, FileArchive, FileAudio, FileSpreadsheet, FileText, FileVideo, File as FileIcon, Loader2, Pause, Play, RotateCw, X } from 'lucide-react';
import type { AttachmentRef, PollBody } from '@talkie/contracts';
import { Avatar } from '@/components/ui/primitives';
import { useI18n } from '@/lib/i18n';
import { cachedAttachment, embeddedThumb, formatBytes, formatDuration, openAttachment } from '@/lib/chat/media';
import { nameOf, useChat } from '@/lib/chat/store';
import { chatStrings, fill } from '@/lib/chat/strings';
import * as engine from '@/lib/chat/engine';
import { Dialog } from '@/components/ui/overlay';

/** Loads (downloads + decrypts) an attachment; `auto` starts at once, otherwise on demand. */
function useAttachment(ref: AttachmentRef, auto: boolean) {
  const [url, setUrl] = useState<string | null>(null);
  const [progress, setProgress] = useState<number | null>(null);
  const [failed, setFailed] = useState(false);
  const local = ref.mediaId.startsWith('local-');
  const load = useCallback(() => {
    if (local && !cachedAttachment(ref)) return;
    setFailed(false);
    setProgress(0);
    const job = cachedAttachment(ref) ?? (local ? undefined : openAttachment(ref, setProgress));
    if (!job) return;
    job
      .then((value) => {
        setUrl(value);
        setProgress(null);
      })
      .catch(() => {
        setFailed(true);
        setProgress(null);
      });
    return job;
  }, [ref, local]);
  useEffect(() => {
    if (cachedAttachment(ref) || auto) load();
  }, [ref, auto, load]);
  return { url, progress, failed, load };
}

function ProgressRing({ value, size = 48, label }: { value: number | null; size?: number; label: string }) {
  const r = size / 2 - 4;
  const c = 2 * Math.PI * r;
  return (
    <span role="img" aria-label={label} className="relative inline-flex items-center justify-center rounded-full bg-black/45 text-white backdrop-blur-sm" style={{ width: size, height: size }}>
      <svg width={size} height={size} className="absolute inset-0 -rotate-90" aria-hidden>
        <circle cx={size / 2} cy={size / 2} r={r} stroke="rgba(255,255,255,.25)" strokeWidth="3" fill="none" />
        {value !== null && <circle cx={size / 2} cy={size / 2} r={r} stroke="white" strokeWidth="3" fill="none" strokeDasharray={c} strokeDashoffset={c * (1 - Math.max(0.03, value))} strokeLinecap="round" className="transition-[stroke-dashoffset] duration-300" />}
      </svg>
      {value === null ? <Download className="size-5" /> : <span className="text-[0.62rem] font-bold tabular-nums">{Math.round(value * 100)}%</span>}
    </span>
  );
}

// ───────── Photo ─────────

export function ImageAttachment({ attachment, uploading, tile = false, more = 0, onOpenAlbum }: { attachment: AttachmentRef; uploading: number | null; tile?: boolean; more?: number; onOpenAlbum?: () => void }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const auto = attachment.size < 15 * 1024 * 1024;
  const { url, progress, failed, load } = useAttachment(attachment, auto);
  const [open, setOpen] = useState(false);
  const thumb = embeddedThumb(attachment.thumb);
  const ratio = attachment.width && attachment.height ? attachment.width / attachment.height : 4 / 3;
  const width = Math.min(320, ratio >= 1 ? 320 : 320 * ratio);
  return (
    <>
      <button
        onClick={() => { if (onOpenAlbum) return onOpenAlbum(); setOpen(true); if (!url) load(); }}
        className={clsx('relative block overflow-hidden bg-surface-3', tile ? 'aspect-square w-full' : 'max-w-full')}
        style={tile ? undefined : { width: `min(${width}px, 62vw)`, aspectRatio: String(Math.max(0.5, Math.min(2.2, ratio))) }}
        aria-label={onOpenAlbum ? (locale === 'bn' ? 'সব ছবি দেখুন' : 'View all photos') : s.photo}
      >
        {thumb && !url && <img src={thumb} alt="" className="absolute inset-0 size-full object-cover" />}
        {url && <motion.img initial={{ opacity: 0 }} animate={{ opacity: 1 }} src={url} alt="" className="absolute inset-0 size-full object-cover" />}
        {((!url && (!tile || !thumb || progress !== null || failed)) || uploading !== null) && (
          <span className="absolute inset-0 flex items-center justify-center">
            {failed ? <RotateCw className="size-8 text-white drop-shadow" aria-label={s.downloadFailed} /> : <ProgressRing value={uploading ?? progress} label={uploading !== null ? s.uploading : s.download} />}
          </span>
        )}
        {!tile && !url && !failed && progress === null && uploading === null && <span className="absolute bottom-2 left-2 rounded-full bg-black/65 px-2 py-0.5 text-[0.7rem] font-semibold text-white">{formatBytes(attachment.size, locale)}</span>}
        {more > 0 && <span className="absolute inset-0 grid place-items-center bg-black/50 text-2xl font-bold text-white">+{more}</span>}
      </button>
      {url && <Lightbox open={open} onClose={() => setOpen(false)} url={url} name={attachment.name} kind="image" />}
    </>
  );
}

export function PhotoAlbum({ attachments, uploading }: { attachments: AttachmentRef[]; uploading: number | null }) {
  const { locale } = useI18n();
  const [open, setOpen] = useState(false);
  const title = locale === 'bn' ? 'সব ছবি দেখুন' : 'View all photos';
  return (
    <>
      <div className="grid w-[min(65vw,340px)] max-w-full grid-cols-2 gap-[3px] overflow-hidden">
        {attachments.slice(0, 4).map((attachment, index) => {
          const overflow = index === 3 && attachments.length > 4;
          return <ImageAttachment key={attachment.mediaId} attachment={attachment} uploading={uploading} tile
            more={overflow ? attachments.length - 3 : 0} onOpenAlbum={overflow ? () => setOpen(true) : undefined} />;
        })}
      </div>
      {open && <Dialog open onClose={() => setOpen(false)} title={title}>
        <div className="grid max-h-[65dvh] grid-cols-2 gap-1 overflow-y-auto px-4 pb-4">
          {attachments.map((attachment) => <ImageAttachment key={attachment.mediaId} attachment={attachment} uploading={uploading} tile />)}
        </div>
      </Dialog>}
    </>
  );
}

// ───────── Video ─────────

export function VideoAttachment({ attachment, uploading }: { attachment: AttachmentRef; uploading: number | null }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const { url, progress, failed, load } = useAttachment(attachment, false);
  const [open, setOpen] = useState(false);
  const thumb = embeddedThumb(attachment.thumb);
  const ratio = attachment.width && attachment.height ? attachment.width / attachment.height : 16 / 9;
  const width = Math.min(320, ratio >= 1 ? 320 : 320 * ratio);
  useEffect(() => {
    if (url && progress === null && !open && !uploading) setOpen((wasRequested) => wasRequested);
  }, [url, progress, open, uploading]);
  return (
    <>
      <button
        onClick={() => (url ? setOpen(true) : (load(), setOpen(true)))}
        className="relative block max-w-full overflow-hidden bg-black"
        style={{ width: `min(${width}px, 62vw)`, aspectRatio: String(Math.max(0.5, Math.min(2.2, ratio))) }}
        aria-label={s.video}
      >
        {thumb && <img src={thumb} alt="" className="absolute inset-0 size-full object-cover" />}
        <span className="absolute inset-0 flex items-center justify-center">
          {uploading !== null || progress !== null ? (
            <ProgressRing value={uploading ?? progress} label={uploading !== null ? s.uploading : s.download} />
          ) : failed ? (
            <RotateCw className="size-8 text-white" />
          ) : (
            <span className="inline-flex size-14 items-center justify-center rounded-full bg-black/50 text-white backdrop-blur-sm">
              <Play className="ml-0.5 size-6 fill-white" />
            </span>
          )}
        </span>
        <span className="absolute bottom-1.5 left-2.5 z-10 flex items-center gap-1 text-[0.72rem] font-semibold text-white [text-shadow:0_1px_3px_rgb(0_0_0/0.6)]">
          <FileVideo className="size-3.5" aria-hidden />
          {attachment.durationMs ? formatDuration(attachment.durationMs) : formatBytes(attachment.size, locale)}
        </span>
      </button>
      {url && <Lightbox open={open} onClose={() => setOpen(false)} url={url} name={attachment.name} kind="video" />}
    </>
  );
}

// ───────── Document ─────────

const docIcon = (name: string, mime: string) => {
  if (/zip|rar|7z|tar|gz/.test(name)) return FileArchive;
  if (/xlsx?|csv|ods/.test(name)) return FileSpreadsheet;
  if (mime.startsWith('audio/')) return FileAudio;
  if (mime.startsWith('video/')) return FileVideo;
  if (/pdf|docx?|txt|odt|pptx?/.test(name)) return FileText;
  return FileIcon;
};

export function DocumentAttachment({ attachment, uploading, mine, delivery }: { attachment: AttachmentRef; uploading: number | null; mine: boolean; delivery?: 'sending' | 'failed' }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const { url, progress, failed, load } = useAttachment(attachment, false);
  const Icon = docIcon(attachment.name.toLowerCase(), attachment.mime);
  const extension = attachment.name.includes('.') ? attachment.name.split('.').pop()!.toUpperCase().slice(0, 5) : '';
  const pdf = extension === 'PDF' || attachment.mime === 'application/pdf';
  const busy = delivery === 'sending' || progress !== null;
  const save = async () => {
    const fileUrl = url ?? await load()?.catch(() => undefined);
    if (!fileUrl) return;
    const link = document.createElement('a');
    link.href = fileUrl;
    link.download = attachment.name;
    link.click();
  };
  return (
    <button onClick={() => void save()} disabled={busy || delivery === 'failed'} className={clsx('mb-1 flex w-72 max-w-full items-center gap-2.5 rounded-xl p-2.5 text-left', mine ? 'bg-[color-mix(in_srgb,var(--bubble-out-text)_6%,transparent)]' : 'bg-surface-3/55')}>
      <span className={clsx('inline-flex size-10 shrink-0 items-center justify-center rounded-lg', pdf ? 'bg-[#993e53] text-white' : 'bg-current/10')}>
        {pdf ? <span className="text-[0.65rem] font-extrabold">PDF</span> : <Icon className="size-5" aria-hidden />}
      </span>
      <span className="min-w-0 flex-1">
        <span className="block truncate text-sm font-semibold">{attachment.name}</span>
        <span className="block text-xs">
          {delivery === 'failed' ? s.failed : uploading !== null ? `${s.uploading} ${Math.round(uploading * 100)}%` : delivery === 'sending' ? s.uploading : progress !== null ? `${Math.round(progress * 100)}%` : failed ? s.downloadFailed : [pdf ? 'PDF' : extension, formatBytes(attachment.size, locale)].filter(Boolean).join(' · ')}
        </span>
      </span>
      <span className="shrink-0" aria-label={s.download}>
        {busy ? <Loader2 className="size-5 animate-spin" /> : failed ? <RotateCw className="size-5" /> : url ? <Check className="size-5" /> : <Download className="size-5" />}
      </span>
    </button>
  );
}

// ───────── Voice note ─────────

const SPEEDS = [1, 1.5, 2];

export function VoiceAttachment({ attachment, uploading, mine, senderId }: { attachment: AttachmentRef; uploading: number | null; mine: boolean; senderId: string }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const state = useChat();
  const { url, progress, failed, load } = useAttachment(attachment, attachment.size < 5 * 1024 * 1024);
  const audio = useRef<HTMLAudioElement | null>(null);
  const [playing, setPlaying] = useState(false);
  const [position, setPosition] = useState(0);
  const [speed, setSpeed] = useState(0);
  const duration = attachment.durationMs ?? 0;
  const bars = attachment.waveform?.length ? attachment.waveform : Array.from({ length: 48 }, (_, i) => 20 + ((i * 37) % 50));

  useEffect(() => {
    if (!url) return;
    const element = new Audio(url);
    element.preload = 'auto';
    element.ontimeupdate = () => setPosition(element.currentTime * 1000);
    element.onended = () => {
      setPlaying(false);
      setPosition(0);
    };
    audio.current = element;
    return () => {
      element.pause();
      audio.current = null;
    };
  }, [url]);

  useEffect(() => {
    if (audio.current) audio.current.playbackRate = SPEEDS[speed]!;
  }, [speed]);

  const toggle = () => {
    if (!audio.current) return load();
    if (playing) audio.current.pause();
    else {
      // Only one voice note plays at a time.
      document.dispatchEvent(new CustomEvent('talkie:voice-play', { detail: audio.current }));
      void audio.current.play();
    }
    setPlaying(!playing);
  };

  useEffect(() => {
    const stop = (event: Event) => {
      if ((event as CustomEvent).detail !== audio.current && audio.current && !audio.current.paused) {
        audio.current.pause();
        setPlaying(false);
      }
    };
    document.addEventListener('talkie:voice-play', stop);
    return () => document.removeEventListener('talkie:voice-play', stop);
  }, []);

  const seek = (fraction: number) => {
    if (!audio.current || !duration) return;
    audio.current.currentTime = (fraction * duration) / 1000;
    setPosition(fraction * duration);
  };

  const done = duration ? Math.min(1, position / duration) : 0;
  return (
    <div className="-mx-1 flex w-72 max-w-full items-center gap-2.5 py-1">
      <span className="relative shrink-0">
        <Avatar name={nameOf(state, senderId)} src={state.profiles[senderId]?.avatarUrl} size={44} />
        <span className={clsx('absolute -right-1 -bottom-1 inline-flex size-5 items-center justify-center rounded-full text-[0.6rem]', mine ? 'bg-[var(--bubble-out-text)] text-[var(--bubble-out)]' : 'bg-brand text-[var(--surface)]')}>🎤</span>
      </span>
      <button onClick={toggle} aria-label={playing ? 'Pause' : 'Play'} className={clsx('inline-flex size-10 shrink-0 items-center justify-center rounded-full', mine ? 'bg-[var(--bubble-ink-20)]' : 'bg-brand-soft text-brand')}>
        {uploading !== null || progress !== null ? <Loader2 className="size-5 animate-spin" /> : failed ? <RotateCw className="size-5" /> : playing ? <Pause className="size-5 fill-current" /> : <Play className="ml-0.5 size-5 fill-current" />}
      </button>
      <div className="min-w-0 flex-1">
        <div
          className="flex h-8 cursor-pointer items-center gap-[2px]"
          role="slider"
          aria-label={s.voice}
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={Math.round(done * 100)}
          tabIndex={0}
          onClick={(event) => {
            const rect = event.currentTarget.getBoundingClientRect();
            seek((event.clientX - rect.left) / rect.width);
          }}
          onKeyDown={(event) => {
            if (event.key === 'ArrowRight') seek(Math.min(1, done + 0.05));
            if (event.key === 'ArrowLeft') seek(Math.max(0, done - 0.05));
          }}
        >
          {bars.map((bar, index) => (
            <span
              key={index}
              className={clsx('w-[3px] flex-1 rounded-full transition-colors', index / bars.length < done ? (mine ? 'bg-[var(--bubble-out-text)]' : 'bg-brand') : mine ? 'bg-[var(--bubble-ink-40)]' : 'bg-subtle/40')}
              style={{ height: `${Math.max(12, bar)}%` }}
            />
          ))}
        </div>
        <div className="flex items-center justify-between text-[0.7rem]">
          <span className="tabular-nums">{formatDuration(playing || position ? position : duration)}</span>
          {url && (
            <button onClick={() => setSpeed((speed + 1) % SPEEDS.length)} aria-label={s.speed} className={clsx('rounded-full px-1.5 font-bold', mine ? 'bg-[var(--bubble-ink-20)]' : 'bg-surface-3')}>
              {SPEEDS[speed]}×
            </button>
          )}
        </div>
      </div>
    </div>
  );
}

// ───────── Poll ─────────

/**
 * Votes as the poll allows them. The server cannot read the poll (it is end-to-end encrypted), so a modified app
 * could vote for an option that does not exist or several in a single-choice poll: those are not counted.
 */
export function fairVotes(votes: Array<{ option: number; userIds: string[] }>, optionCount: number, multiple: boolean) {
  const valid = votes.filter((v) => v.option >= 0 && v.option < optionCount).sort((a, b) => a.option - b.option);
  if (multiple) return valid;
  const counted = new Set<string>();
  return valid.map((v) => ({ option: v.option, userIds: v.userIds.filter((u) => !counted.has(u) && (counted.add(u), true)) }));
}

export function PollView({ poll, conversationId, messageId, votes: raw, mine }: { poll: PollBody; conversationId: string; messageId: string; votes: Array<{ option: number; userIds: string[] }>; mine: boolean }) {
  const votes = fairVotes(raw, poll.options.length, poll.multiple);
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const state = useChat();
  const me = state.me?.userId ?? '';
  const [showVotes, setShowVotes] = useState(false);
  const total = new Set(votes.flatMap((v) => v.userIds)).size;
  const chosen = votes.filter((v) => v.userIds.includes(me)).map((v) => v.option);
  const max = Math.max(1, ...votes.map((v) => v.userIds.length));
  const choose = (index: number) => {
    const next = poll.multiple ? (chosen.includes(index) ? chosen.filter((o) => o !== index) : [...chosen, index]) : chosen.includes(index) ? [] : [index];
    void engine.vote(conversationId, messageId, next);
  };
  return (
    <div className="w-72 max-w-full py-1">
      <p className="text-[1rem] font-bold">{poll.question}</p>
      <p className="mb-2 text-xs opacity-70">{poll.multiple ? s.selectMany : s.selectOne}</p>
      <div className="space-y-2" role="group" aria-label={poll.question}>
        {poll.options.map((option, index) => {
          const count = votes.find((v) => v.option === index)?.userIds.length ?? 0;
          const selected = chosen.includes(index);
          return (
            <button key={index} onClick={() => choose(index)} className="block w-full text-left" aria-pressed={selected}>
              <span className="flex items-center gap-2.5">
                <span className={clsx('inline-flex size-5 shrink-0 items-center justify-center border-2', poll.multiple ? 'rounded-md' : 'rounded-full', selected ? (mine ? 'border-[var(--bubble-out-text)] bg-[var(--bubble-out-text)] text-[var(--bubble-out)]' : 'border-brand bg-brand text-[var(--surface)]') : 'border-current opacity-60')}>
                  {selected && <Check className="size-3" strokeWidth={3.5} />}
                </span>
                <span className="flex-1 text-sm font-medium">{option}</span>
                <span className="text-sm font-semibold tabular-nums">{count}</span>
              </span>
              <span className={clsx('mt-1.5 ml-7.5 block h-1.5 overflow-hidden rounded-full', mine ? 'bg-[var(--bubble-ink-25)]' : 'bg-surface-3')}>
                <motion.span className={clsx('block h-full rounded-full', mine ? 'bg-[var(--bubble-out-text)]' : 'bg-brand')} initial={false} animate={{ width: `${(count / max) * 100}%` }} />
              </span>
            </button>
          );
        })}
      </div>
      <button onClick={() => setShowVotes(true)} className={clsx('mt-3 w-full border-t pt-2 text-center text-sm font-semibold', mine ? 'border-[var(--bubble-ink-25)]' : 'border-border text-brand')}>
        {total ? s.viewVotes : fill(s.votes, { n: 0 })}
      </button>
      <Dialog open={showVotes} onClose={() => setShowVotes(false)} title={poll.question}>
        <div className="space-y-4 px-5 pb-6">
          {poll.options.map((option, index) => {
            const voters = votes.find((v) => v.option === index)?.userIds ?? [];
            return (
              <div key={index}>
                <p className="mb-2 flex justify-between text-sm font-bold">
                  <span>{option}</span>
                  <span className="text-muted">{fill(s.votes, { n: voters.length })}</span>
                </p>
                <ul className="space-y-1.5">
                  {voters.map((id) => (
                    <li key={id} className="flex items-center gap-2.5 text-sm">
                      <Avatar name={nameOf(state, id, s.you)} src={state.profiles[id]?.avatarUrl} size={28} />
                      {nameOf(state, id, s.you)}
                    </li>
                  ))}
                </ul>
              </div>
            );
          })}
        </div>
      </Dialog>
    </div>
  );
}

// ───────── Lightbox ─────────

export function Lightbox({ open, onClose, url, name, kind }: { open: boolean; onClose: () => void; url: string; name: string; kind: 'image' | 'video' }) {
  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => event.key === 'Escape' && onClose();
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [open, onClose]);
  if (typeof document === 'undefined') return null;
  return createPortal(
    <AnimatePresence>
      {open && (
        <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} className="fixed inset-x-0 top-0 z-[90] flex h-dvh flex-col bg-black/92 pt-[env(safe-area-inset-top)] pr-[env(safe-area-inset-right)] pb-[env(safe-area-inset-bottom)] pl-[env(safe-area-inset-left)] backdrop-blur" role="dialog" aria-modal="true" aria-label={name}>
          <div className="flex shrink-0 items-center justify-between p-3 text-white">
            <span className="truncate px-2 text-sm font-medium">{name}</span>
            <div className="flex gap-1">
              <a href={url} download={name} className="inline-flex size-10 items-center justify-center rounded-full hover:bg-white/10" aria-label="Download">
                <Download className="size-5" />
              </a>
              <button onClick={onClose} className="inline-flex size-10 items-center justify-center rounded-full hover:bg-white/10" aria-label="Close">
                <X className="size-5" />
              </button>
            </div>
          </div>
          <div className="flex min-h-0 flex-1 items-center justify-center p-4" onClick={onClose}>
            {kind === 'image' ? (
              <motion.img initial={{ scale: 0.94 }} animate={{ scale: 1 }} src={url} alt={name} className="max-h-full max-w-full rounded-lg object-contain shadow-2xl" onClick={(e) => e.stopPropagation()} />
            ) : (
              <video src={url} controls autoPlay playsInline className="max-h-full max-w-full rounded-lg shadow-2xl" onClick={(e) => e.stopPropagation()} />
            )}
          </div>
        </motion.div>
      )}
    </AnimatePresence>,
    document.body,
  );
}
