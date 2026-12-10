'use client';

import { useEffect, useMemo, useRef, useState, type PointerEventHandler, type RefObject } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { Camera, FileText, Mic, Pause, Play, Plus, SendHorizontal, Trash2, X } from 'lucide-react';
import type { PollBody } from '@talkie/contracts';
import { Button, Switch } from '@/components/ui/primitives';
import { Dialog } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { useI18n } from '@/lib/i18n';
import { ApiError } from '@/lib/api';
import { chatStrings, fill } from '@/lib/chat/strings';
import { formatBytes, formatDuration, kindOf, startRecording, type Recording } from '@/lib/chat/media';

const MAX_FILE = 2 * 1024 * 1024 * 1024;

export function CameraDialog({ onClose, onCapture }: { onClose: () => void; onCapture: (file: File) => void }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const bn = locale === 'bn';
  const preview = useRef<HTMLVideoElement>(null);
  const [ready, setReady] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<'camera' | 'photo' | null>(null);

  useEffect(() => {
    let active = true;
    let stream: MediaStream | undefined;
    async function connect() {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' } }, audio: false });
        if (!active) {
          stream.getTracks().forEach((track) => track.stop());
          return;
        }
        const video = preview.current;
        if (video) {
          video.srcObject = stream;
          await video.play();
        }
      } catch {
        stream?.getTracks().forEach((track) => track.stop());
        if (active) setError('camera');
      }
    }
    void connect();
    return () => {
      active = false;
      stream?.getTracks().forEach((track) => track.stop());
    };
  }, []);

  function takePhoto() {
    const video = preview.current;
    if (!video?.videoWidth || !video.videoHeight || saving) return;
    const canvas = document.createElement('canvas');
    const scale = Math.min(1, 2560 / Math.max(video.videoWidth, video.videoHeight));
    canvas.width = Math.round(video.videoWidth * scale);
    canvas.height = Math.round(video.videoHeight * scale);
    const context = canvas.getContext('2d');
    if (!context) return;
    context.drawImage(video, 0, 0, canvas.width, canvas.height);
    setError(null);
    setSaving(true);
    canvas.toBlob((blob) => {
      if (preview.current !== video) return;
      if (blob) onCapture(new File([blob], `Talkie-${Date.now()}.jpg`, { type: 'image/jpeg' }));
      else {
        setSaving(false);
        setError('photo');
      }
    }, 'image/jpeg', 0.9);
  }

  return (
    <Dialog open onClose={onClose} title={s.camera}>
      <div className="space-y-3 px-5 pb-5">
        <video ref={preview} autoPlay muted playsInline onCanPlay={() => setReady(true)} hidden={error === 'camera'}
          className="aspect-video w-full rounded-2xl bg-surface-2 object-contain" />
        {error && <p role="alert" className="text-sm text-danger">
          {error === 'camera'
            ? (bn ? 'ক্যামেরা খোলা যায়নি। ক্যামেরার অনুমতি দেখে আবার চেষ্টা করুন।' : 'Couldn’t open the camera. Check camera permissions and try again.')
            : (bn ? 'ছবি তোলা যায়নি। আবার চেষ্টা করুন।' : 'Couldn’t take the photo. Try again.')}
        </p>}
        {error !== 'camera' && <Button type="button" block loading={saving} disabled={!ready} leading={<Camera />} onClick={takePhoto}>{bn ? 'ছবি তুলুন' : 'Take photo'}</Button>}
      </div>
    </Dialog>
  );
}

/** Preview of files about to be sent, with a caption and the HD option for photos. */
export function AttachDialog({ files, onClose, onSend }: { files: File[]; onClose: () => void; onSend: (files: File[], caption: string, hd: boolean) => void }) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const [list, setList] = useState<File[]>(files);
  const [selected, setSelected] = useState(0);
  const [caption, setCaption] = useState('');
  const [hd, setHd] = useState(false);
  useEffect(() => {
    setList(files);
    setSelected(0);
    setCaption('');
  }, [files]);
  const previews = useMemo(() => list.map((file) => (kindOf(file) === 'image' || kindOf(file) === 'video' ? URL.createObjectURL(file) : null)), [list]);
  useEffect(() => () => previews.forEach((url) => url && URL.revokeObjectURL(url)), [previews]);
  const current = list[selected];
  const pdf = current != null && (current.type === 'application/pdf' || /\.pdf$/i.test(current.name));
  const hasPhotos = list.some((file) => kindOf(file) === 'image');
  return (
    <Dialog open={files.length > 0} onClose={onClose} title={pdf && list.length === 1 ? (locale === 'bn' ? 'PDF পাঠান' : 'Send PDF') : s.sendFiles.replace('{n}', String(list.length))} wide>
      {current && (
        <div className="flex min-h-0 flex-col gap-4 px-5 pb-5">
          <div className={clsx('flex items-center justify-center overflow-hidden rounded-2xl', pdf ? 'min-h-28 border border-border bg-surface-2 px-4 py-3' : 'chat-wallpaper h-72')}>
            {kindOf(current) === 'image' && previews[selected] ? (
              <img src={previews[selected]!} alt={current.name} className="max-h-full max-w-full object-contain" />
            ) : kindOf(current) === 'video' && previews[selected] ? (
              <video src={previews[selected]!} controls className="max-h-full max-w-full" />
            ) : pdf ? (
              <div className="flex w-full items-center gap-3 text-left">
                <span className="inline-flex size-12 shrink-0 items-center justify-center rounded-xl bg-[#993e53] text-xs font-extrabold text-white">PDF</span>
                <div className="min-w-0 flex-1">
                  <p className="break-words font-semibold">{current.name}</p>
                  <p className="text-sm text-muted">PDF · {formatBytes(current.size, locale)}</p>
                </div>
              </div>
            ) : (
              <div className="flex flex-col items-center text-center">
                <span className="inline-flex size-20 items-center justify-center rounded-3xl bg-brand-soft text-brand">
                  <FileText className="size-10" aria-hidden />
                </span>
                <p className="mt-3 max-w-xs truncate font-semibold">{current.name}</p>
                <p className="text-sm text-muted">{formatBytes(current.size, locale)}</p>
              </div>
            )}
          </div>
          {list.length > 1 && (
            <div className="scrollbar-thin flex gap-2 overflow-x-auto pb-1">
              {list.map((file, index) => (
                <div key={`${file.name}-${index}`} className="relative shrink-0">
                  <button onClick={() => setSelected(index)} className={clsx('size-14 overflow-hidden rounded-xl border-2', index === selected ? 'border-brand' : 'border-transparent')}>
                    {previews[index] && kindOf(file) === 'image' ? <img src={previews[index]!} alt="" className="size-full object-cover" /> : <span className="flex size-full items-center justify-center bg-surface-2 text-[0.6rem] font-bold">{file.name.split('.').pop()?.toUpperCase()}</span>}
                  </button>
                  <button
                    onClick={() => {
                      const next = list.filter((_, i) => i !== index);
                      setList(next);
                      setSelected(Math.min(selected, next.length - 1));
                      if (!next.length) onClose();
                    }}
                    aria-label="Remove"
                    className="absolute -top-1.5 -right-1.5 inline-flex size-5 items-center justify-center rounded-full bg-text text-bg"
                  >
                    <X className="size-3" />
                  </button>
                </div>
              ))}
            </div>
          )}
          <div className="flex items-center gap-3">
            <input
              value={caption}
              onChange={(e) => setCaption(e.target.value)}
              onKeyDown={(e) => e.key === 'Enter' && (e.preventDefault(), onSend(list, caption.trim(), hd))}
              placeholder={s.addCaption}
              maxLength={4000}
              autoFocus
              className="h-12 min-w-0 flex-1 rounded-2xl border border-border-strong bg-surface px-4 outline-none focus:border-transparent focus:ring-1 focus:ring-[var(--ring-field)]"
            />
            {hasPhotos && (
              <label className="flex shrink-0 items-center gap-2 text-sm font-bold">
                {s.hd}
                <Switch checked={hd} onChange={setHd} label={s.hd} />
              </label>
            )}
            <button onClick={() => onSend(list, caption.trim(), hd)} aria-label={s.send} className="bg-brand-gradient inline-flex size-12 shrink-0 items-center justify-center rounded-full text-on-brand shadow-card">
              <SendHorizontal className="size-5" />
            </button>
          </div>
        </div>
      )}
    </Dialog>
  );
}

export function PollDialog({ open, initial, onClose, onSave }: {
  open: boolean; initial?: PollBody; onClose: () => void; onSave: (poll: PollBody) => Promise<void>;
}) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const [question, setQuestion] = useState('');
  const [options, setOptions] = useState(['', '']);
  const [multiple, setMultiple] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const submitting = useRef(false);
  useEffect(() => {
    if (open) {
      setQuestion(initial?.question ?? '');
      setOptions(initial?.options ?? ['', '']);
      setMultiple(initial?.multiple ?? false);
      setError('');
    }
  }, [open, initial]);
  const filled = options.map((o) => o.trim()).filter(Boolean);
  const valid = question.trim() && filled.length >= 2 && new Set(filled).size === filled.length;
  const submit = async () => {
    if (!valid || submitting.current) return;
    submitting.current = true;
    setSaving(true);
    setError('');
    try {
      await onSave({ question: question.trim(), options: filled, multiple });
      onClose();
    } catch (failure) {
      setError(failure instanceof ApiError && failure.code === 'conflict'
        ? (locale === 'bn' ? 'পোল বদলেছে বা এতে ভোট পড়েছে। সর্বশেষ পোলটি খুলুন।' : 'The poll changed or received votes. Open the latest poll.')
        : (locale === 'bn' ? 'পোল সেভ হয়নি। আবার চেষ্টা করুন।' : 'Couldn’t save the poll. Try again.'));
    } finally {
      submitting.current = false;
      setSaving(false);
    }
  };
  return (
    <Dialog open={open} onClose={() => { if (!submitting.current) onClose(); }} title={initial ? (locale === 'bn' ? 'পোল সম্পাদনা করুন' : 'Edit poll') : s.createPoll}>
      <form
        className="space-y-4 px-5 pb-5"
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        <fieldset disabled={saving} className="space-y-4">
        <label className="block space-y-1.5">
          <span className="text-sm font-semibold">{s.question}</span>
          <input value={question} maxLength={255} onChange={(e) => setQuestion(e.target.value)} placeholder={s.questionPlaceholder} autoFocus className="h-12 w-full rounded-2xl border border-border-strong bg-surface px-4 outline-none focus:border-transparent focus:ring-1 focus:ring-[var(--ring-field)]" />
        </label>
        <div className="space-y-2">
          {options.map((option, index) => (
            <div key={index} className="flex items-center gap-2">
              <input
                value={option}
                maxLength={100}
                onChange={(e) => {
                  const next = [...options];
                  next[index] = e.target.value;
                  if (index === options.length - 1 && e.target.value && options.length < 12) next.push('');
                  setOptions(next);
                }}
                placeholder={fill(s.option, { n: index + 1 })}
                aria-label={fill(s.option, { n: index + 1 })}
                className="h-11 flex-1 rounded-xl border border-border bg-surface-2 px-4 outline-none focus:border-transparent focus:bg-surface focus:ring-1 focus:ring-[var(--ring-field)]"
              />
              {options.length > 2 && (
                <button type="button" onClick={() => setOptions(options.filter((_, i) => i !== index))} aria-label="Remove" className="inline-flex size-9 items-center justify-center rounded-full text-muted hover:bg-surface-2">
                  <X className="size-4" />
                </button>
              )}
            </div>
          ))}
          {options.length < 12 && options.every((o) => o.trim()) && (
            <button type="button" onClick={() => setOptions([...options, ''])} className="flex items-center gap-2 text-sm font-semibold text-brand">
              <Plus className="size-4" aria-hidden />
              {s.addOption}
            </button>
          )}
        </div>
        <label className="flex items-center justify-between rounded-2xl bg-surface-2 px-4 py-3">
          <span className="text-sm font-semibold">{s.allowMultiple}</span>
          <Switch checked={multiple} onChange={setMultiple} label={s.allowMultiple} />
        </label>
        </fieldset>
        {error && <p role="alert" className="text-sm text-danger">{error}</p>}
        <Button type="submit" block loading={saving} disabled={!valid || saving}>
          {initial ? (locale === 'bn' ? 'সেভ করুন' : 'Save changes') : s.send}
        </Button>
      </form>
    </Dialog>
  );
}

/** Voice note recorder bar: live level, timer, cancel and send. */
export type RecordingMode = 'hands-free' | 'held' | 'send' | 'cancel';

const liveBars = 37;
const barPitch = 4;

function RecordingWaveform({ recording, active }: { recording: RefObject<Recording | null>; active: boolean }) {
  const bars = useRef<SVGGElement>(null);
  const levels = useRef(new Array<number>(liveBars).fill(-1));
  useEffect(() => {
    const group = bars.current;
    if (!active || !group) return;
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    const rects = Array.from(group.children);
    let transition: Animation | undefined;
    const timer = setInterval(() => {
      const rec = recording.current;
      if (!rec) return;
      levels.current.copyWithin(0, 1);
      levels.current[liveBars - 1] = rec.level();
      rects.forEach((rect, index) => {
        const level = levels.current[index] ?? -1;
        const height = Math.max(2, 2 + level * 20);
        rect.setAttribute('height', String(height));
        rect.setAttribute('y', String((24 - height) / 2));
        rect.setAttribute('opacity', level < 0 ? '.26' : '1');
      });
      transition?.cancel();
      if (!reduceMotion.matches) {
        transition = group.animate([{ transform: 'translateX(0)' }, { transform: `translateX(-${barPitch}px)` }], 64);
      }
    }, 70);
    return () => {
      clearInterval(timer);
      transition?.cancel();
    };
  }, [active, recording]);

  return <svg className={clsx('h-6 min-w-0 flex-1 overflow-hidden', active ? 'text-brand' : 'text-muted')}
    viewBox={`0 0 ${(liveBars - 1) * barPitch} 24`} preserveAspectRatio="none" aria-hidden>
    <g ref={bars} fill="currentColor" transform={`translate(-${barPitch} 0)`}>
      {Array.from({ length: liveBars }, (_, index) => (
        <rect key={index} x={index * barPitch + 1} y="11" width="2" height="2" rx="1" opacity=".26" />
      ))}
    </g>
  </svg>;
}

export function VoiceRecorder({ mode, onSend, onCancel }: {
  mode: RecordingMode;
  onSend: (result: { blob: Blob; durationMs: number; waveform: number[] }) => void;
  onCancel: () => void;
}) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const toast = useToast();
  const recording = useRef<Recording | null>(null);
  const [seconds, setSeconds] = useState(0);
  const [ready, setReady] = useState(false);
  const [paused, setPaused] = useState(false);
  const [finishing, setFinishing] = useState(false);

  useEffect(() => {
    let cancelled = false;
    let timer: ReturnType<typeof setInterval> | undefined;
    startRecording()
      .then((rec) => {
        if (cancelled) return rec.cancel();
        recording.current = rec;
        setReady(true);
        timer = setInterval(() => {
          if (recording.current !== rec) return;
          const at = rec.elapsed();
          setSeconds(Math.floor(at / 1000));
          if (at >= 15 * 60_000) void finish();
        }, 250);
      })
      .catch(() => {
        if (cancelled) return;
        toast(s.micDenied, 'error');
        onCancel();
      });
    return () => {
      cancelled = true;
      if (timer) clearInterval(timer);
      recording.current?.cancel();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const finish = async () => {
    const rec = recording.current;
    recording.current = null;
    if (!rec) return;
    setFinishing(true);
    try {
      const result = await rec.stop();
      if (result.durationMs < 700 || !result.blob.size) return onCancel();
      onSend(result);
    } catch {
      toast(locale === 'bn' ? 'ভয়েস রেকর্ডিং পাঠানো যায়নি' : 'Couldn’t send the voice recording', 'error');
      onCancel();
    }
  };
  useEffect(() => {
    if (mode === 'cancel') onCancel();
    if (mode === 'send' && ready) void finish();
    // The recorder can become ready after the pointer is released.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mode, ready]);

  return (
    <motion.div initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} className="flex flex-1 items-center gap-2" aria-label={s.recording}>
      <button
        type="button" disabled={finishing}
        onClick={() => {
          recording.current?.cancel();
          recording.current = null;
          onCancel();
        }}
        aria-label={s.cancel}
        className="inline-flex size-11 shrink-0 items-center justify-center rounded-full text-danger hover:bg-danger-soft"
      >
        <Trash2 className="size-5" />
      </button>
      <div className="flex min-h-12 min-w-0 flex-1 flex-col justify-center rounded-[1.5rem] bg-surface-2 px-3 py-1">
        <div className="flex min-w-0 items-center gap-2">
          {paused ? <Pause className="size-3 shrink-0 text-muted" aria-label={locale === 'bn' ? 'রেকর্ডিং থামানো আছে' : 'Recording paused'} />
            : <span className={clsx('size-2 shrink-0 rounded-full', ready && !finishing ? 'bg-danger motion-safe:animate-pulse' : 'bg-border-strong')} aria-hidden />}
          <span className="min-w-8 shrink-0 tabular-nums">{formatDuration(seconds * 1000)}</span>
          <RecordingWaveform recording={recording} active={ready && !paused && !finishing} />
        </div>
        {mode === 'held' && <span className="text-center text-xs text-muted">{locale === 'bn' ? '← টেনে বাতিল' : '← Slide to cancel'}</span>}
      </div>
      {mode === 'hands-free' && <button type="button" disabled={!ready || finishing} onClick={() => {
        const rec = recording.current;
        if (!rec) return;
        if (paused) rec.resume();
        else rec.pause();
        setPaused(!paused);
      }} aria-label={paused ? (locale === 'bn' ? 'আবার শুরু' : 'Resume') : (locale === 'bn' ? 'বিরতি' : 'Pause')}
        className="grid size-11 shrink-0 place-items-center rounded-full bg-surface-2 text-text">
        {paused ? <Play className="size-5" /> : <Pause className="size-5" />}
      </button>}
      <motion.button type="button" whileTap={{ scale: 0.9 }} disabled={!ready || finishing || mode !== 'hands-free'} onClick={() => void finish()} aria-label={s.send} className="bg-brand-gradient inline-flex size-12 shrink-0 items-center justify-center rounded-full text-on-brand shadow-card disabled:opacity-60">
        <SendHorizontal className="size-5" />
      </motion.button>
    </motion.div>
  );
}

export const MicButton = ({ onClick, onPointerDown, label }: { onClick: () => void; onPointerDown: PointerEventHandler<HTMLButtonElement>; label: string }) => (
  <motion.button whileTap={{ scale: 0.9 }} onClick={(event) => { if (event.detail === 0) onClick(); }} onPointerDown={onPointerDown} onContextMenu={(event) => event.preventDefault()} aria-label={label} className="bg-brand-gradient inline-flex size-12 shrink-0 touch-none items-center justify-center rounded-full text-on-brand shadow-[0_10px_24px_-10px_var(--brand)]">
    <Mic className="size-5" />
  </motion.button>
);

export const validFiles = (files: File[], s: ReturnType<typeof chatStrings>, toast: (m: string, t?: 'error') => void) => {
  const ok = files.filter((file) => file.size <= MAX_FILE);
  if (ok.length < files.length) toast(s.tooLarge, 'error');
  return ok;
};

export { AnimatePresence };
