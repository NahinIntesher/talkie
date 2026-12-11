'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { Check, CircleDot, ChevronLeft, ChevronRight, Download, FileArchive, FileAudio, FileSpreadsheet, FileText, FileVideo, File as FileIcon, ListChecks, Loader2, Mic, Pause, Play, RotateCw, X } from 'lucide-react';
import type { AttachmentRef, PollBody } from '@talkie/contracts';
import { Avatar } from '@/components/ui/primitives';
import { useI18n } from '@/lib/i18n';
import { ApiError } from '@/lib/api';
import { cachedAttachment, embeddedThumb, formatBytes, formatDuration, openAttachment } from '@/lib/chat/media';
import { nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { chatStrings, fill } from '@/lib/chat/strings';
import * as engine from '@/lib/chat/engine';
import { Dialog } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { PdfReader } from './pdf-reader';
import { cycleVoiceSpeed, seekVoice, toggleVoice, useVoicePlayback } from '@/lib/chat/voice-playback';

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

export function ImageAttachment({ attachment, uploading, tile = false, more = 0, onOpen }: { attachment: AttachmentRef; uploading: number | null; tile?: boolean; more?: number; onOpen?: () => void }) {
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
        onClick={() => { if (onOpen) return onOpen(); setOpen(true); if (!url) load(); }}
        className={clsx('relative block overflow-hidden bg-surface-3', tile ? 'size-full' : 'max-w-full')}
        style={tile ? undefined : { width: `min(${width}px, 62vw)`, aspectRatio: String(Math.max(0.5, Math.min(2.2, ratio))) }}
        aria-label={more ? (locale === 'bn' ? 'সব মিডিয়া দেখুন' : 'View all media') : s.photo}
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

export function attachmentIsVideo(kind: ChatMessage['kind'], attachment: AttachmentRef) {
  return kind === 'video' || /^video\//.test(attachment.mime);
}

export function PhotoAlbum({ attachments, uploading, kind, onOpen }: { attachments: AttachmentRef[]; uploading: number | null; kind: ChatMessage['kind']; onOpen: (item: AttachmentRef) => void }) {
  return (
      <div className={clsx('grid w-[min(65vw,340px)] max-w-full grid-cols-2 auto-rows-fr gap-[3px] overflow-hidden',
        attachments.length === 2 ? 'aspect-[1.55]' : 'aspect-square')}>
        {attachments.slice(0, 4).map((attachment, index) => {
          const more = index === 3 && attachments.length > 4 ? attachments.length - 3 : 0;
          const Tile = attachmentIsVideo(kind, attachment) ? VideoAttachment : ImageAttachment;
          return <div key={attachment.mediaId} className={clsx('min-h-0 min-w-0', attachments.length === 3 && index === 0 && 'row-span-2')}>
            <Tile attachment={attachment} uploading={uploading} tile more={more} onOpen={() => onOpen(attachment)} />
          </div>;
        })}
      </div>
  );
}

// ───────── Video ─────────

export function VideoAttachment({ attachment, uploading, tile = false, more = 0, onOpen }: { attachment: AttachmentRef; uploading: number | null; tile?: boolean; more?: number; onOpen?: () => void }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const { url, progress, failed, load } = useAttachment(attachment, false);
  const [open, setOpen] = useState(false);
  const thumb = embeddedThumb(attachment.thumb);
  const ratio = attachment.width && attachment.height ? attachment.width / attachment.height : 16 / 9;
  const width = Math.min(320, ratio >= 1 ? 320 : 320 * ratio);
  return (
    <>
      <button
        onClick={() => { if (onOpen) return onOpen(); if (!url) load(); setOpen(true); }}
        className={clsx('relative block max-w-full overflow-hidden bg-black', tile && 'size-full')}
        style={tile ? undefined : { width: `min(${width}px, 62vw)`, aspectRatio: String(Math.max(0.5, Math.min(2.2, ratio))) }}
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
        {more > 0 && <span className="absolute inset-0 z-20 grid place-items-center bg-black/50 text-2xl font-bold text-white">+{more}</span>}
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
  const downloadedPdf = pdf && !mine && url;
  const [reading, setReading] = useState(false);
  const closeReader = useCallback(() => setReading(false), []);
  const openReader = () => { setReading(true); if (!url) load(); };
  const busy = delivery === 'sending' || uploading !== null || progress !== null;
  const available = delivery !== 'failed' && !attachment.mediaId.startsWith('local-');
  const actionStyle = clsx('grid size-11 shrink-0 place-items-center rounded-xl transition-colors after:absolute after:inset-0 after:rounded-xl after:content-[\'\'] focus-visible:outline-2 focus-visible:outline-current',
    mine ? 'bg-[var(--bubble-ink-12)] hover:bg-[var(--bubble-ink-20)]' : 'bg-surface-2 hover:bg-surface');
  const save = async () => {
    const fileUrl = await load()?.catch(() => undefined);
    if (!fileUrl) return;
    const link = document.createElement('a');
    link.href = fileUrl;
    link.download = attachment.name;
    document.body.append(link);
    link.click();
    link.remove();
  };
  const label = `${s.download} ${attachment.name}`;
  const details = <><span className="line-clamp-2 text-sm font-medium wrap-anywhere" title={attachment.name}>{attachment.name}</span>
    <span className="block text-xs">
      {delivery === 'failed' ? s.failed : uploading !== null ? `${s.uploading} ${Math.round(uploading * 100)}%` : delivery === 'sending' ? s.uploading : progress !== null ? `${Math.round(progress * 100)}%` : failed ? s.downloadFailed : [formatBytes(attachment.size, locale), pdf ? 'PDF' : extension].filter(Boolean).join(' · ')}
    </span></>;
  const openLabel = locale === 'bn' ? 'PDF দেখুন' : 'View PDF';
  return (
    <>
    <div className={clsx('relative mb-1 flex w-72 max-w-full items-center gap-2.5 rounded-xl p-2.5 text-left',
      mine ? 'bg-[color-mix(in_srgb,var(--bubble-out-inset)_6%,transparent)]' : 'bg-surface-3/55')}>
      <span className={clsx('inline-flex size-10 shrink-0 items-center justify-center rounded-lg', pdf ? 'bg-[#993e53] text-white' : 'bg-current/10')}>
        {pdf ? <span className="text-[0.65rem] font-extrabold">PDF</span> : <Icon className="size-5" aria-hidden />}
      </span>
      {pdf && available && delivery !== 'sending' ?
        <button type="button" onClick={openReader} className="min-w-0 flex-1 rounded-md text-left hover:underline" aria-label={`${openLabel} · ${attachment.name}`}>{details}</button>
        : <span className="min-w-0 flex-1">{details}</span>}
      {busy ? (
        <span className="grid size-11 shrink-0 place-items-center" role="status" aria-label={delivery === 'sending' || uploading !== null ? s.uploading : s.download}>
          <Loader2 className="size-5 animate-spin" aria-hidden />
        </span>
      ) : available ? (
        downloadedPdf
          ? <button type="button" onClick={openReader} aria-label={openLabel} className={actionStyle}><FileText className="size-5" aria-hidden /></button>
          : url
          ? <a href={url} download={attachment.name} aria-label={label} title={label} className={actionStyle}><Download className="size-5" aria-hidden /></a>
          : <button type="button" onClick={() => void save()} aria-label={label} title={label} className={actionStyle}>
              {failed ? <RotateCw className="size-5" aria-hidden /> : <Download className="size-5" aria-hidden />}
            </button>
      ) : null}
    </div>
    {reading && <PdfReader name={attachment.name} locale={locale} url={url} failed={failed} retry={load} close={closeReader} />}
    </>
  );
}

// ───────── Voice note ─────────

export function VoiceAttachment({ attachment, uploading, mine, senderId, conversationId, messageId, meta }: {
  attachment: AttachmentRef;
  uploading: number | null;
  mine: boolean;
  senderId: string;
  conversationId: string;
  messageId: string;
  meta?: React.ReactNode;
}) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const profile = useChat((state) => state.profiles[senderId]);
  const active = useVoicePlayback((state) => state.messageId === messageId);
  const playing = useVoicePlayback((state) => active && state.playing);
  const loading = useVoicePlayback((state) => active && state.loading);
  const failed = useVoicePlayback((state) => active && state.failed);
  const position = useVoicePlayback((state) => active ? state.position : 0);
  const duration = useVoicePlayback((state) => active ? state.duration : attachment.durationMs ?? 0);
  const speed = useVoicePlayback((state) => playing ? state.speed : 1);
  const bars = attachment.waveform?.length ? attachment.waveform : Array<number>(48).fill(25);
  const done = duration ? Math.min(1, position / duration) : 0;
  const buttonStyle = mine ? 'bg-[var(--bubble-ink-20)]' : 'bg-brand-soft text-brand';
  const badge = playing ? (
    <button type="button" onClick={cycleVoiceSpeed} aria-label={s.speed} className={clsx('grid h-9 min-w-11 shrink-0 place-items-center rounded-full px-1 text-xs font-semibold tabular-nums', buttonStyle)}>
      {speed}×
    </button>
  ) : (
    <span className="relative shrink-0">
      <Avatar name={profile?.nickname || profile?.displayName || profile?.username || ''} src={profile?.avatarUrl} size={40} />
      <span className={clsx('absolute -bottom-0.5 grid size-[18px] place-items-center rounded-full', mine ? '-right-0.5 bg-[var(--bubble-out-text)] text-[var(--bubble-out)]' : '-left-0.5 bg-brand-soft text-brand')}>
        <Mic className="size-3" aria-hidden />
      </span>
    </span>
  );
  return (
    <div className="-mx-1 flex w-72 max-w-full items-center gap-2 py-1">
      {mine && <span className="flex w-11 shrink-0 justify-center">{badge}</span>}
      <button type="button" disabled={uploading !== null || loading || attachment.mediaId.startsWith('local-')}
        onClick={() => void toggleVoice(conversationId, messageId, attachment)}
        aria-label={playing ? (locale === 'bn' ? 'বিরতি' : 'Pause') : (locale === 'bn' ? 'চালান' : 'Play')}
        className={clsx('grid size-11 shrink-0 place-items-center rounded-full', buttonStyle)}>
        {uploading !== null || loading ? <Loader2 className="size-[19px] animate-spin" /> : failed ? <RotateCw className="size-[19px]" /> : playing ? <Pause className="size-5 fill-current" aria-hidden /> : <Play className="size-[21px] translate-x-px fill-current" strokeWidth={1.5} aria-hidden />}
      </button>
      <div className="min-w-0 flex-1">
        <div className="relative mx-1 flex h-7 items-center gap-[2px]">
          {bars.map((bar, index) => (
            <span key={index} aria-hidden className={clsx('w-[3px] flex-1 rounded-full', index / bars.length < done ? (mine ? 'bg-[var(--bubble-out-text)]' : 'bg-brand') : mine ? 'bg-[var(--bubble-ink-40)]' : 'bg-subtle/50')}
              style={{ height: Math.min(100, Math.max(12, bar)) + '%' }} />
          ))}
          <span aria-hidden className={clsx('pointer-events-none absolute size-2.5 -translate-x-1/2 rounded-full', mine ? 'bg-[var(--bubble-out-text)]' : 'bg-brand')} style={{ left: done * 100 + '%' }} />
          {active && duration > 0 && <input type="range" min={0} max={duration} value={Math.min(position, duration)} step={100}
            aria-label={locale === 'bn' ? 'ভয়েস প্লেব্যাকের অবস্থান' : 'Voice playback position'}
            onChange={(event) => seekVoice(Number(event.target.value))} className="absolute inset-0 h-full w-full cursor-pointer opacity-0 focus-visible:opacity-100" />}
        </div>
        <div className="flex flex-wrap items-baseline justify-between gap-x-1 text-[0.7rem]">
          <span className="tabular-nums">{formatDuration(playing || position ? position : duration)}</span>
          {meta}
        </div>
      </div>
      {!mine && <span className="flex w-11 shrink-0 justify-center">{badge}</span>}
    </div>
  );
}

// ───────── Poll ─────────

type PollVotes = NonNullable<ChatMessage['pollVotes']>;

/**
 * Votes as the poll allows them. The server cannot read the poll (it is end-to-end encrypted), so a modified app
 * could vote for an option that does not exist or several in a single-choice poll: those are not counted.
 */
export function fairVotes(votes: PollVotes, optionCount: number, multiple: boolean) {
  const valid = votes.filter((v) => v.option >= 0 && v.option < optionCount).sort((a, b) => a.option - b.option);
  if (multiple) return valid;
  const counted = new Set<string>();
  return valid.map((v) => ({ option: v.option, userIds: v.userIds.filter((u) => !counted.has(u) && (counted.add(u), true)) }));
}

export function PollView({ poll, conversationId, messageId, revision, votes: raw, mine, meta }: {
  poll: PollBody; conversationId: string; messageId: string; revision: string | null; votes: PollVotes; mine: boolean; meta?: React.ReactNode;
}) {
  const votes = fairVotes(raw, poll.options.length, poll.multiple);
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const toast = useToast();
  const me = useChat((state) => state.me?.userId ?? '');
  const profiles = useChat((state) => state.profiles);
  const total = new Set(votes.flatMap((v) => v.userIds)).size;
  const chosen = votes.filter((v) => v.userIds.includes(me)).map((v) => v.option);
  const pending = messageId.startsWith('local:');
  const submitting = useRef(false);
  const [saving, setSaving] = useState(false);
  const [open, setOpen] = useState(false);
  const close = useCallback(() => setOpen(false), []);
  const choose = async (index: number) => {
    if (pending || submitting.current) return;
    const next = poll.multiple ? (chosen.includes(index) ? chosen.filter((o) => o !== index) : [...chosen, index]) : chosen.includes(index) ? [] : [index];
    submitting.current = true;
    setSaving(true);
    try {
      await engine.vote(conversationId, messageId, next, revision);
    } catch (error) {
      const changed = error instanceof ApiError && error.details?.reason === 'poll_changed';
      toast(changed ? (locale === 'bn' ? 'পোল বদলেছে। নতুন অপশন দেখে ভোট দিন।' : 'The poll changed. Review the updated options before voting.')
        : (locale === 'bn' ? 'ভোট সেভ হয়নি। আবার চেষ্টা করুন।' : 'Couldn’t save your vote. Try again.'), 'error');
    } finally {
      submitting.current = false;
      setSaving(false);
    }
  };
  return (
    <div className={clsx('w-[19rem] max-w-full overflow-hidden rounded-xl text-text',
      '[--poll-accent:light-dark(#895200,#ffc735)] [--poll-on-accent:light-dark(#fff,#211400)]',
      mine ? 'bg-[var(--poll-out-surface)]' : 'bg-surface')}>
      <div className="px-3 pt-2.5 pb-2">
        <p className="text-base leading-snug font-semibold wrap-anywhere">{poll.question}</p>
        <p className="mt-1 flex items-center gap-1.5 text-xs text-muted">
          {poll.multiple ? <ListChecks className="size-3.5" aria-hidden /> : <CircleDot className="size-3.5" aria-hidden />}
          {poll.multiple ? s.selectMany : s.selectOne}
        </p>
      </div>
      <div className="space-y-1 px-2 pb-1" role="group" aria-label={poll.question} aria-busy={saving}>
        {poll.options.map((option, index) => {
          const voterIds = votes.find((v) => v.option === index)?.userIds ?? [];
          const selected = chosen.includes(index);
          return (
            <button key={index} type="button" disabled={pending || saving} onClick={() => void choose(index)}
              className="block min-h-12 w-full rounded-[0.7rem] px-2 py-1.5 text-left hover:bg-text/5 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[var(--poll-accent)]"
              aria-pressed={selected}>
              <span className="flex items-center gap-2.5">
                <span className={clsx('grid size-[22px] shrink-0 place-items-center self-start rounded-full border-[1.5px]',
                  selected ? 'border-[var(--poll-accent)] bg-[var(--poll-accent)] text-[var(--poll-on-accent)]' : 'border-muted')}>
                  {selected && <Check className="size-3.5" strokeWidth={2.5} aria-hidden />}
                </span>
                <span className="min-w-0 flex-1 text-sm wrap-anywhere">{option}</span>
                <span className="flex shrink-0 items-center gap-1 text-xs text-muted tabular-nums">
                  {voterIds.slice(0, 2).map((id) => {
                    const profile = profiles[id];
                    return profile && <Avatar key={id} name={profile.nickname || profile.displayName || profile.username} src={profile.avatarUrl} size={16} />;
                  })}
                  {voterIds.length.toLocaleString(locale === 'bn' ? 'bn-BD' : 'en')}
                </span>
              </span>
              <span className="mt-1.5 ml-8 block h-1.5 overflow-hidden rounded-full bg-[color-mix(in_srgb,var(--poll-accent)_20%,transparent)]" aria-hidden>
                <motion.span className="block h-full rounded-full bg-[var(--poll-accent)]" initial={false} animate={{ width: (total ? voterIds.length / total * 100 : 0) + '%' }} />
              </span>
            </button>
          );
        })}
      </div>
      {meta && <div className="px-3 pb-1.5">{meta}</div>}
      {!pending && <button type="button" aria-haspopup="dialog" onClick={() => setOpen(true)}
        className="min-h-11 w-full border-t border-text/12 px-2 text-center text-sm font-semibold text-[var(--poll-accent)] transition-colors hover:bg-surface-2">
        {s.viewVotes}
      </button>}
      {open && <PollResultsDialog poll={poll} votes={raw} onClose={close} />}
    </div>
  );
}

function PollResultsDialog({ poll, votes: raw, onClose }: { poll: PollBody; votes: PollVotes; onClose: () => void }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const number = new Intl.NumberFormat(locale === 'bn' ? 'bn-BD' : 'en');
  const profiles = useChat((state) => state.profiles);
  const me = useChat((state) => state.me?.userId);
  const votes = fairVotes(raw, poll.options.length, poll.multiple);
  const voterTotal = new Set(votes.flatMap((vote) => vote.userIds)).size;
  useEffect(() => {
    const ids = fairVotes(raw, poll.options.length, poll.multiple).flatMap((vote) => vote.userIds);
    void engine.loadProfiles(ids);
  }, [raw, poll.options.length, poll.multiple]);

  return (
    <Dialog open onClose={onClose} title={s.pollDetails}>
      <div className="scrollbar-thin min-h-0 overflow-y-auto px-5 pt-1 pb-6">
        <div className="mb-5">
          <p className="text-xl font-semibold wrap-anywhere">{poll.question}</p>
          <p className="mt-1 text-sm text-muted">{voterTotal === 1 ? s.personVoted : fill(s.peopleVoted, { n: number.format(voterTotal) })}</p>
        </div>
        <div className="space-y-3">
          {poll.options.map((option, index) => {
            const voters = votes.find((v) => v.option === index)?.userIds ?? [];
            return (
              <section key={index} className="overflow-hidden rounded-2xl border border-border">
                <h3 className="flex items-start justify-between gap-3 bg-surface-2 px-3.5 py-2.5 text-sm font-semibold">
                  <span className="min-w-0 wrap-anywhere">{option}</span>
                  <span className="shrink-0 font-normal text-muted">
                    {voters.length === 1 ? s.oneVote : fill(s.votes, { n: number.format(voters.length) })}
                  </span>
                </h3>
                {voters.length > 0 && <ul className="divide-y divide-border px-3.5">
                  {voters.map((id) => {
                    const profile = profiles[id];
                    const name = id === me ? s.you : profile?.nickname || profile?.displayName || (profile?.username ? `@${profile.username}` : locale === 'bn' ? 'অজানা ব্যবহারকারী' : 'Unknown user');
                    return (
                      <li key={id} className="flex items-center gap-2.5 py-2 text-sm">
                        <Avatar name={name} src={profile?.avatarUrl} size={32} />
                        <span className="min-w-0 break-words">{name}</span>
                      </li>
                    );
                  })}
                </ul>}
                {!voters.length && <p className="px-3.5 py-2 text-sm text-muted">{locale === 'bn' ? 'এখনও কেউ ভোট দেননি' : 'No votes yet'}</p>}
              </section>
            );
          })}
        </div>
      </div>
    </Dialog>
  );
}

// ───────── Lightbox ─────────

type GalleryNavigation = { previous?: () => void; next?: () => void; footer?: React.ReactNode };

export function MediaGallery({ conversationId, messageId, attachment, kind, onClose }: {
  conversationId: string; messageId: string; attachment: AttachmentRef; kind: ChatMessage['kind']; onClose: () => void;
}) {
  const { locale } = useI18n();
  const thread = useChat((state) => state.threads[conversationId]);
  const initial = `${messageId}/${attachment.mediaId}`;
  const [selected, setSelected] = useState(initial);
  const entries = (thread?.items ?? []).flatMap((m) =>
    !m.deletedAt && (m.kind === 'image' || m.kind === 'video')
      ? ((m.body?.attachments as AttachmentRef[] | undefined) ?? []).filter((a) => !a.mediaId.startsWith('local-'))
        .map((ref) => ({ id: `${m.id}/${ref.mediaId}`, ref, kind: m.kind }))
      : []);
  if (!entries.some(({ id }) => id === initial)) entries.push({ id: initial, ref: attachment, kind });
  const index = Math.max(0, entries.findIndex((entry) => entry.id === selected));
  const entry = entries[index]!;
  const label = (en: string, bn: string) => locale === 'bn' ? bn : en;
  return <GalleryItem key={entry.id} attachment={entry.ref} video={attachmentIsVideo(entry.kind, entry.ref)} onClose={onClose}
    previous={index > 0 ? () => setSelected(entries[index - 1]!.id) : undefined}
    next={index + 1 < entries.length ? () => setSelected(entries[index + 1]!.id) : undefined}
    footer={<div className="flex items-center gap-2 overflow-x-auto px-3 pb-2">
      {thread?.hasMore && <button type="button" disabled={thread.loadingPage} onClick={() => void engine.loadOlder(conversationId)} className="shrink-0 rounded-lg bg-white/10 px-3 py-2 text-sm text-white">
        {thread.loadingPage ? label('Loading…', 'লোড হচ্ছে…') : thread.pageFailed ? label('Retry', 'আবার চেষ্টা') : label('Older media', 'পুরোনো মিডিয়া')}
      </button>}
      <span className="shrink-0 text-xs text-white/80">{index + 1} / {entries.length}</span>
      {entries.slice(Math.max(0, index - 8), index + 9).map(({ id, ref, kind: type }) => {
        const thumb = embeddedThumb(ref.thumb);
        return <button key={id} type="button" aria-label={ref.name} aria-current={id === entry.id}
          onClick={() => setSelected(id)} className={clsx('grid size-12 shrink-0 place-items-center overflow-hidden rounded-lg border text-white', id === entry.id ? 'border-amber-400' : 'border-white/30')}>
          {thumb ? <img src={thumb} alt="" className="size-full object-cover" /> : attachmentIsVideo(type, ref) ? <Play className="size-4" /> : <FileIcon className="size-4" />}
        </button>;
      })}
    </div>} />;
}

function GalleryItem({ attachment, video, onClose, ...nav }: GalleryNavigation & { attachment: AttachmentRef; video: boolean; onClose: () => void }) {
  const { url, failed, load } = useAttachment(attachment, true);
  const { locale } = useI18n();
  return <Lightbox open onClose={onClose} url={url} name={attachment.name} kind={video ? 'video' : 'image'} {...nav}
    placeholder={failed ? <button type="button" className="rounded-lg bg-white/10 px-4 py-2 text-white" onClick={load}>{locale === 'bn' ? 'আবার চেষ্টা করুন' : 'Retry loading media'}</button>
      : <Loader2 className="size-7 animate-spin text-white" role="status" aria-label={locale === 'bn' ? 'লোড হচ্ছে' : 'Loading media'} />} />;
}

export function Lightbox({ open, onClose, url, name, kind, previous, next, footer, placeholder }: GalleryNavigation & { open: boolean; onClose: () => void; url: string | null; name: string; kind: 'image' | 'video'; placeholder?: React.ReactNode }) {
  const { locale } = useI18n();
  const download = chatStrings(locale).download;
  const gesture = useRef<{ x: number; y: number } | null>(null);
  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
      if (event.target instanceof HTMLInputElement || event.target instanceof HTMLVideoElement) return;
      if (event.key === 'ArrowLeft') previous?.();
      if (event.key === 'ArrowRight') next?.();
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [open, onClose, previous, next]);
  if (typeof document === 'undefined') return null;
  return createPortal(
    <AnimatePresence>
      {open && (
        <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} className="fixed inset-x-0 top-0 z-[90] flex h-dvh flex-col bg-black/92 pt-[env(safe-area-inset-top)] pr-[env(safe-area-inset-right)] pb-[env(safe-area-inset-bottom)] pl-[env(safe-area-inset-left)] backdrop-blur" role="dialog" aria-modal="true" aria-label={name}>
          <div className="flex shrink-0 items-center justify-between p-3 text-white">
            <span className="truncate px-2 text-sm font-medium">{name}</span>
            <div className="flex gap-1">
              {url && <a href={url} download={name} className="inline-flex size-10 items-center justify-center rounded-full hover:bg-white/10" aria-label={download} title={download}>
                <Download className="size-5" />
              </a>}
              <button onClick={onClose} className="inline-flex size-10 items-center justify-center rounded-full hover:bg-white/10" aria-label="Close">
                <X className="size-5" />
              </button>
            </div>
          </div>
          <div className="relative flex min-h-0 flex-1 items-center justify-center p-4"
            onClick={(event) => { if (event.target === event.currentTarget) onClose(); }}
            onTouchStart={(event) => { const touch = event.touches[0]; if (event.touches.length === 1 && touch && !(event.target instanceof HTMLVideoElement)) gesture.current = { x: touch.clientX, y: touch.clientY }; }}
            onTouchCancel={() => { gesture.current = null; }}
            onTouchEnd={(event) => {
              const start = gesture.current, end = event.changedTouches[0];
              gesture.current = null;
              if (!start || !end || Math.abs(end.clientY - start.y) > 65) return;
              const distance = end.clientX - start.x;
              if (distance > 60) previous?.();
              if (distance < -60) next?.();
            }}>
            {!url ? placeholder : kind === 'image' ? (
              <motion.img initial={{ scale: 0.94 }} animate={{ scale: 1 }} src={url} alt={name} className="max-h-full max-w-full rounded-lg object-contain shadow-2xl" onClick={(e) => e.stopPropagation()} />
            ) : (
              <video src={url} controls autoPlay playsInline className="max-h-full max-w-full rounded-lg shadow-2xl" onClick={(e) => e.stopPropagation()} />
            )}
            {previous && <button type="button" aria-label={locale === 'bn' ? 'আগের মিডিয়া' : 'Previous media'} onClick={previous} className="absolute left-2 top-1/2 grid size-11 -translate-y-1/2 place-items-center rounded-full bg-black/70 text-white"><ChevronLeft /></button>}
            {next && <button type="button" aria-label={locale === 'bn' ? 'পরের মিডিয়া' : 'Next media'} onClick={next} className="absolute right-2 top-1/2 grid size-11 -translate-y-1/2 place-items-center rounded-full bg-black/70 text-white"><ChevronRight /></button>}
          </div>
          {footer}
        </motion.div>
      )}
    </AnimatePresence>,
    document.body,
  );
}
