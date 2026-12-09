'use client';

import { use, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { motion } from 'motion/react';
import clsx from 'clsx';
import { ArrowLeft, Ban, Check, CheckCircle2, ChevronDown, Copy, Globe, Hourglass, Lock, Mic, MicOff, Smartphone, Sparkles, Users, Video, VideoOff } from 'lucide-react';
import type { MeetingLobbyPresence } from '@talkie/contracts';
import { Avatar, Button, Logo } from '@/components/ui/primitives';
import { PreferenceControls } from '@/components/ui/preferences';
import { MeetingRoom } from '@/components/meet/room';
import { useI18n } from '@/lib/i18n';
import { useSession } from '@/lib/session';
import { api } from '@/lib/api';
import { loadProfiles } from '@/lib/chat/engine';
import { nameOf, useChat } from '@/lib/chat/store';
import { join, leave, loadMeeting, resetMeet, setPreview, useMeet } from '@/lib/meet/engine';
import { setTabTitle } from '@/lib/tab-title';

const copy = {
  en: {
    ready: 'Ready to join?',
    host: 'Hosted by {name}',
    inCall: '{n} in the meeting',
    nobody: 'No one has joined yet',
    checkingPresence: 'Checking who’s here…',
    presenceUnavailable: 'Couldn’t check who’s here',
    morePeople: ' and {n} more',
    joinNow: 'Join now',
    ask: 'Ask to join',
    asking: 'Asking to be let in…',
    waitingHint: 'Someone in the meeting will let you in soon.',
    denied: 'You can’t join this meeting',
    deniedHint: 'Someone in the meeting declined your request.',
    removed: 'You were removed from the meeting',
    ended: 'You left the meeting',
    meetingEnded: 'The meeting has ended',
    endedByMe: 'You ended the meeting for everyone',
    rejoin: 'Rejoin',
    home: 'Return to home',
    missing: 'Check your meeting code',
    missingHint: 'Make sure you entered the right code in the link.',
    camera: 'Camera',
    microphone: 'Microphone',
    blur: 'Blur background',
    noCamera: 'Camera is off',
    permission: 'Camera and mic blocked',
    copyLink: 'Copy link',
    copied: 'Copied',
    you: 'You',
    back: 'Back',
    encrypted: 'End-to-end encrypted',
  },
  bn: {
    ready: 'যোগ দিতে প্রস্তুত?',
    host: 'হোস্ট: {name}',
    inCall: 'মিটিংয়ে {n} জন আছেন',
    nobody: 'এখনো কেউ মিটিংয়ে যোগ দেননি',
    checkingPresence: 'কারা আছেন দেখা হচ্ছে…',
    presenceUnavailable: 'কারা আছেন দেখা যাচ্ছে না',
    morePeople: ' ও আরও {n} জন',
    joinNow: 'এখনই যোগ দিন',
    ask: 'যোগ দেওয়ার অনুরোধ',
    asking: 'ঢোকার অনুমতি চাওয়া হচ্ছে…',
    waitingHint: 'মিটিংয়ের কেউ শীঘ্রই আপনাকে ঢুকতে দেবেন।',
    denied: 'আপনি এই মিটিংয়ে যোগ দিতে পারবেন না',
    deniedHint: 'মিটিংয়ের কেউ আপনার অনুরোধ নাকচ করেছেন।',
    removed: 'আপনাকে মিটিং থেকে সরানো হয়েছে',
    ended: 'আপনি মিটিং থেকে বেরিয়েছেন',
    meetingEnded: 'মিটিং শেষ হয়েছে',
    endedByMe: 'আপনি সবার জন্য মিটিং শেষ করেছেন',
    rejoin: 'আবার যোগ দিন',
    home: 'হোমে ফিরুন',
    missing: 'মিটিং কোডটি দেখুন',
    missingHint: 'লিংকে সঠিক কোড লেখা হয়েছে কিনা নিশ্চিত করুন।',
    camera: 'ক্যামেরা',
    microphone: 'মাইক্রোফোন',
    blur: 'ব্যাকগ্রাউন্ড ঝাপসা',
    noCamera: 'ক্যামেরা বন্ধ',
    permission: 'ক্যামেরা ও মাইক বন্ধ করা আছে',
    copyLink: 'লিংক কপি',
    copied: 'কপি হয়েছে',
    you: 'আপনি',
    back: 'ফিরে যান',
    encrypted: 'এন্ড-টু-এন্ড এনক্রিপ্টেড',
  },
};

export default function MeetingPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = use(params);
  const { locale } = useI18n();
  const { status } = useSession();
  const router = useRouter();
  const phase = useMeet((s) => s.phase);
  const meetingTitle = useMeet((s) => s.meeting?.title);
  const [destination, setDestination] = useState<'checking' | 'choose' | 'web'>('checking');
  useEffect(() => {
    const android = /Android/i.test(navigator.userAgent);
    const requestedWeb = new URLSearchParams(location.search).get('open') === 'web';
    const validCode = /^[a-z]{3}-[a-z]{4}-[a-z]{3}$/.test(code);
    setDestination(android && validCode && !requestedWeb ? 'choose' : 'web');
  }, [code]);
  const webPath = `/meet/${encodeURIComponent(code)}?open=web`;

  // The tab names the meeting, like Google Meet: "Weekly sync | Talkie Meet" (or its code).
  useEffect(() => {
    setTabTitle(`${meetingTitle || code} | Talkie Meet`);
  }, [meetingTitle, code]);
  useEffect(() => () => setTabTitle(null), []);

  useEffect(() => {
    if (destination !== 'web') return;
    if (status === 'signed_out') router.replace(`/signin?next=${encodeURIComponent(webPath)}`);
    if (status === 'signed_in') {
      const existing = useMeet.getState();
      if (['in', 'joining', 'waiting'].includes(existing.phase)) {
        if (existing.code !== code) router.replace(`/meet/${existing.code}`);
      } else void loadMeeting(code);
    }
    return () => {
      const s = useMeet.getState();
      if (s.code !== code || s.phase === 'in') return;
      if (s.phase === 'waiting' || s.phase === 'joining') void leave();
      resetMeet();
    };
  }, [status, code, router, destination, webPath]);

  // A room that is closing has no media left to show: the next screen (left / ended) replaces it.
  if (destination === 'web' && phase === 'in') return <MeetingRoom />;
  const bn = locale === 'bn';
  return (
    <div className="ambient flex min-h-dvh flex-col">
      <header className="flex items-center justify-between gap-3 px-4 py-3 sm:px-6 sm:py-4">
        <Link href="/app/meet" aria-label="Talkie" className="shrink-0">
          <Logo />
        </Link>
        <PreferenceControls />
      </header>
      <main className="flex flex-1 items-center justify-center px-4 pt-2 pb-8 sm:px-6 sm:pb-12">
        {destination === 'checking' ? (
          <div role="status" aria-label={bn ? 'লোড হচ্ছে' : 'Loading'} className="size-8 animate-spin rounded-full border-[3px] border-brand/25 border-t-brand" />
        ) : destination === 'choose' ? (
          <section className="w-full max-w-md rounded-3xl border border-border bg-surface p-6 shadow-soft sm:p-8">
            <div className="grid size-12 place-items-center rounded-2xl bg-brand-soft text-brand"><Video className="size-6" aria-hidden /></div>
            <h1 className="mt-4 text-2xl font-extrabold">{bn ? 'টকি মিট' : 'Talkie Meet'}</h1>
            <p className="mt-1 font-mono text-sm text-subtle">{code}</p>
            <div className="mt-5 grid gap-2">
              <a href={`talkie://meet/${code}`} className="flex min-h-12 items-center gap-3 rounded-xl bg-brand-soft px-4 font-bold text-brand hover:opacity-80">
                <Smartphone className="size-5" aria-hidden />{bn ? 'অ্যাপে খুলুন' : 'Open in app'}
              </a>
              <button type="button" onClick={() => {
                history.replaceState(history.state, '', webPath);
                setDestination('web');
              }} className="flex min-h-12 items-center gap-3 rounded-xl border border-border px-4 text-left font-bold hover:bg-surface-2">
                <Globe className="size-5" aria-hidden />{bn ? 'ওয়েবসাইটে খুলুন' : 'Open in website'}
              </button>
            </div>
          </section>
        ) : phase === 'lobby' || phase === 'joining' ? <Lobby /> : <Status />}
      </main>
    </div>
  );
}

function Lobby() {
  const { locale } = useI18n();
  const t = copy[locale];
  const { user } = useSession();
  const chat = useChat();
  const { meeting, phase, error } = useMeet();
  const video = useRef<HTMLVideoElement>(null);
  const [mic, setMic] = useState(true);
  const [cam, setCam] = useState(true);
  const [blur, setBlur] = useState(false);
  const [level, setLevel] = useState(0);
  const [devices, setDevices] = useState<MediaDeviceInfo[]>([]);
  const [videoDevice, setVideoDevice] = useState<string>('');
  const [audioDevice, setAudioDevice] = useState<string>('');
  const [denied, setDenied] = useState(false);

  // Live preview of camera and microphone level before joining.
  useEffect(() => {
    let stream: MediaStream | null = null;
    let raf = 0;
    let context: AudioContext | null = null;
    (async () => {
      try {
        stream = await navigator.mediaDevices.getUserMedia({
          video: cam ? { deviceId: videoDevice || undefined, width: 1280, height: 720 } : false,
          audio: { deviceId: audioDevice || undefined, echoCancellation: true, noiseSuppression: true },
        });
        setDenied(false);
        setDevices(await navigator.mediaDevices.enumerateDevices());
        if (video.current) video.current.srcObject = cam ? stream : null;
        setPreview({ video: stream.getVideoTracks()[0], audio: stream.getAudioTracks()[0] });
        context = new AudioContext();
        const analyser = context.createAnalyser();
        analyser.fftSize = 256;
        context.createMediaStreamSource(stream).connect(analyser);
        const data = new Uint8Array(analyser.fftSize);
        const tick = () => {
          analyser.getByteTimeDomainData(data);
          let peak = 0;
          for (const value of data) peak = Math.max(peak, Math.abs(value - 128) / 128);
          setLevel(peak);
          raf = requestAnimationFrame(tick);
        };
        tick();
      } catch {
        setDenied(true);
      }
    })();
    return () => {
      cancelAnimationFrame(raf);
      stream?.getTracks().forEach((track) => track.stop());
      void context?.close();
    };
  }, [cam, videoDevice, audioDevice]);

  const [copied, setCopied] = useState(false);
  if (!meeting) return null;
  // Hosts, invited people and anyone on an open link go straight in; everyone else asks first.
  const invited = !!chat.me && meeting.inviteeIds.includes(chat.me.userId);
  const direct = meeting.myRole !== 'participant' || (!meeting.controls.locked && (meeting.access === 'open' || invited));
  const cameras = devices.filter((d) => d.kind === 'videoinput');
  const microphones = devices.filter((d) => d.kind === 'audioinput');
  const hostName = nameOf(chat, meeting.hostId, t.you);
  const copyLink = () =>
    void navigator.clipboard.writeText(`${window.location.origin}/meet/${meeting.code}`).then(() => {
      setCopied(true);
      setTimeout(() => setCopied(false), 1800);
    });
  const round = (on: boolean, danger = false) =>
    clsx(
      'inline-flex size-12 items-center justify-center rounded-full backdrop-blur-md transition-[background-color,transform] active:scale-95 sm:size-14',
      on ? (danger ? 'bg-red-500 text-white hover:bg-red-500/90' : 'bg-sky-500 text-white hover:bg-sky-500/90') : 'bg-white/15 text-white ring-1 ring-white/25 hover:bg-white/25',
    );
  return (
    <motion.div initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} className="grid w-full max-w-6xl items-center gap-6 lg:grid-cols-[minmax(0,1.5fr)_minmax(320px,1fr)] lg:gap-12">
      {/* Preview */}
      <div className="min-w-0">
        <div className="relative aspect-[4/5] max-h-[58dvh] w-full overflow-hidden rounded-[1.75rem] bg-[#0d0f1a] shadow-float ring-1 ring-white/10 min-[480px]:aspect-video min-[480px]:max-h-none">
          <video ref={video} autoPlay playsInline muted className={clsx('absolute inset-0 size-full scale-x-[-1] object-contain transition-[filter]', (!cam || denied) && 'invisible', blur && 'blur-md')} />
          {(!cam || denied) && (
            <div className="absolute inset-0 flex flex-col items-center justify-center gap-4 px-6 pb-20 text-center">
              <span className="pointer-events-none absolute size-56 rounded-full bg-brand/15 blur-3xl" aria-hidden />
              <Avatar name={user?.displayName ?? ''} src={user?.avatarUrl} size={104} className="relative ring-4 ring-white/10" />
              <span className="relative inline-flex items-center gap-2 rounded-full bg-white/10 px-3.5 py-1.5 text-sm font-bold text-white/85 backdrop-blur">
                <VideoOff className="size-4" aria-hidden />
                {denied ? t.permission : t.noCamera}
              </span>
            </div>
          )}
          {/* Name chip and mic level */}
          <div className="absolute top-3 left-3 flex max-w-[calc(100%-1.5rem)] items-center gap-2 rounded-full bg-black/45 py-1.5 pr-3.5 pl-2 text-sm font-bold text-white backdrop-blur-md">
            <span className="flex h-4 items-end gap-0.5" aria-hidden>
              {[0.2, 0.5, 0.8].map((threshold, index) => (
                <span key={index} className={clsx('w-1 rounded-full transition-all duration-75', mic && !denied && level > threshold * 0.4 ? 'bg-emerald-400' : 'bg-white/35')} style={{ height: `${6 + index * 4}px` }} />
              ))}
            </span>
            <span className="truncate">{user?.displayName}</span>
          </div>
          <div className="absolute inset-x-0 bottom-0 flex items-center justify-center gap-3 bg-gradient-to-t from-black/70 via-black/30 to-transparent px-4 pt-14 pb-4 sm:gap-4 sm:pb-5">
            <button type="button" onClick={() => setMic(!mic)} aria-label={t.microphone} title={t.microphone} aria-pressed={!mic} className={round(!mic, true)}>
              {mic ? <Mic className="size-5" /> : <MicOff className="size-5" />}
            </button>
            <button type="button" onClick={() => setCam(!cam)} aria-label={t.camera} title={t.camera} aria-pressed={!cam} className={round(!cam, true)}>
              {cam ? <Video className="size-5" /> : <VideoOff className="size-5" />}
            </button>
            <button type="button" onClick={() => setBlur(!blur)} aria-label={t.blur} title={t.blur} aria-pressed={blur} disabled={!cam || denied} className={clsx(round(blur), 'disabled:opacity-40')}>
              <Sparkles className="size-5" />
            </button>
          </div>
        </div>
        <div className="mt-3 grid gap-2.5 min-[560px]:grid-cols-2 sm:mt-4 sm:gap-3">
          <DevicePicker icon={<Mic className="size-4" />} label={t.microphone} value={audioDevice} onChange={setAudioDevice} options={microphones} />
          <DevicePicker icon={<Video className="size-4" />} label={t.camera} value={videoDevice} onChange={setVideoDevice} options={cameras} />
        </div>
      </div>

      {/* Details and join */}
      <div className="rounded-[1.75rem] border border-border bg-surface/80 p-5 shadow-soft backdrop-blur sm:p-7">
        <span className="inline-flex items-center gap-1.5 rounded-full bg-success-soft px-2.5 py-1 text-xs font-extrabold text-success">
          <Lock className="size-3.5" aria-hidden />
          {t.encrypted}
        </span>
        <h1 className="mt-4 text-2xl font-extrabold tracking-tight text-balance [overflow-wrap:anywhere] sm:text-3xl">{meeting.title || t.ready}</h1>
        <div className="mt-5 space-y-3">
          <div className="flex items-center gap-3">
            <Avatar name={meeting.hostId === user?.id ? (user?.displayName ?? hostName) : hostName} src={meeting.hostId === user?.id ? user?.avatarUrl : chat.profiles[meeting.hostId]?.avatarUrl} size={40} />
            <div className="min-w-0">
              <p className="truncate font-bold">{hostName}</p>
              <p className="text-sm font-semibold text-subtle">{locale === 'bn' ? 'হোস্ট' : 'Host'}</p>
            </div>
          </div>
          <LobbyPresence key={meeting.code} code={meeting.code} />
        </div>
        {error && <p role="alert" className="mt-5 rounded-2xl bg-danger-soft px-4 py-3 text-sm font-semibold text-danger">{error}</p>}
        <Button size="lg" block className="mt-6" loading={phase === 'joining'} onClick={() => void join({ mic, cam, blur, videoDevice: videoDevice || undefined, audioDevice: audioDevice || undefined })}>
          {direct ? t.joinNow : t.ask}
        </Button>
        <div className="mt-3 flex items-center gap-2 rounded-2xl bg-surface-2 p-1.5 pl-4">
          <span className="min-w-0 flex-1 truncate font-mono text-sm font-semibold text-muted">{meeting.code}</span>
          <button type="button" onClick={copyLink} className="inline-flex h-9 shrink-0 items-center gap-1.5 rounded-xl bg-surface px-3 text-sm font-bold text-text shadow-soft transition-colors hover:bg-surface-3">
            {copied ? <Check className="size-4 text-success" aria-hidden /> : <Copy className="size-4" aria-hidden />}
            {copied ? t.copied : t.copyLink}
          </button>
        </div>
        <Link href="/app/meet" className="mt-4 inline-flex items-center gap-1.5 text-sm font-bold text-subtle transition-colors hover:text-text">
          <ArrowLeft className="size-4" aria-hidden />
          {t.back}
        </Link>
      </div>
    </motion.div>
  );
}

function LobbyPresence({ code }: { code: string }) {
  const { locale, digits } = useI18n();
  const t = copy[locale];
  const profiles = useChat((state) => state.profiles);
  const [presence, setPresence] = useState<MeetingLobbyPresence | null>(null);
  const [unavailable, setUnavailable] = useState(false);

  useEffect(() => {
    let pending: AbortController | null = null;
    const refresh = async () => {
      if (pending || document.visibilityState !== 'visible') return;
      const request = new AbortController();
      pending = request;
      const timeout = window.setTimeout(() => request.abort(), 10_000);
      try {
        const next = await api<MeetingLobbyPresence>(`/meet/meetings/${encodeURIComponent(code)}/lobby`, { signal: request.signal });
        if (pending !== request) return;
        setPresence(next);
        setUnavailable(false);
        void loadProfiles(next.participantIds);
      } catch {
        if (pending === request) {
          setPresence(null);
          setUnavailable(true);
        }
      } finally {
        window.clearTimeout(timeout);
        if (pending === request) pending = null;
      }
    };
    const check = () => void refresh();
    check();
    const timer = window.setInterval(check, 12_000);
    document.addEventListener('visibilitychange', check);
    return () => {
      const request = pending;
      pending = null;
      request?.abort();
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', check);
    };
  }, [code]);

  const people = (presence?.participantIds ?? []).flatMap((id) => profiles[id] ? [profiles[id]] : []);
  const extra = (presence?.participantCount ?? 0) - people.length;
  const label = !presence ? (unavailable ? t.presenceUnavailable : t.checkingPresence)
    : presence.participantCount === 0 ? t.nobody
      : !people.length ? t.inCall.replace('{n}', digits(presence.participantCount))
        : people.map((person) => person.displayName || person.username).join(', ') + (extra > 0 ? t.morePeople.replace('{n}', digits(extra)) : '');
  return (
    <div className="flex min-h-10 items-center gap-3" role="status">
      {people.length ? (
        <span className="flex shrink-0 -space-x-2" aria-hidden>
          {people.map((person) => <Avatar key={person.id} name={person.displayName || person.username} src={person.avatarUrl} size={30} className="ring-2 ring-surface" />)}
        </span>
      ) : (
        <span className="inline-flex size-10 shrink-0 items-center justify-center rounded-full bg-surface-2 text-muted">
          <Users className="size-5" aria-hidden />
        </span>
      )}
      <p className="min-w-0 text-sm text-muted [overflow-wrap:anywhere]">{label}</p>
    </div>
  );
}

function DevicePicker({ icon, label, value, onChange, options }: { icon: React.ReactNode; label: string; value: string; onChange: (value: string) => void; options: MediaDeviceInfo[] }) {
  return (
    <label className="relative flex h-12 min-w-0 items-center gap-2.5 rounded-2xl border border-border bg-surface px-3.5 text-sm font-semibold shadow-soft transition-colors focus-within:ring-1 focus-within:ring-[var(--ring-field)] hover:bg-surface-2">
      <span className="shrink-0 text-subtle">{icon}</span>
      <span className="sr-only">{label}</span>
      <select value={value} onChange={(e) => onChange(e.target.value)} className="h-full min-w-0 flex-1 cursor-pointer appearance-none truncate bg-transparent pr-6 outline-none">
        {!options.length && <option value="">{label}</option>}
        {options.map((d) => (
          <option key={d.deviceId} value={d.deviceId}>
            {d.label || label}
          </option>
        ))}
      </select>
      <ChevronDown className="pointer-events-none absolute right-3.5 size-4 text-subtle" aria-hidden />
    </label>
  );
}

function Status() {
  const { locale } = useI18n();
  const t = copy[locale];
  const { phase, code, endReason } = useMeet();
  const content = {
    loading: { icon: null, title: '', hint: '' },
    waiting: { icon: <Hourglass className="size-10" />, title: t.asking, hint: t.waitingHint },
    denied: { icon: <Ban className="size-10" />, title: t.denied, hint: t.deniedHint },
    removed: { icon: <Ban className="size-10" />, title: t.removed, hint: '' },
    ended: { icon: <CheckCircle2 className="size-10" />, title: endReason === 'ended-by-me' ? t.endedByMe : endReason === 'ended' ? t.meetingEnded : t.ended, hint: '' },
    missing: { icon: <Ban className="size-10" />, title: t.missing, hint: t.missingHint },
  }[phase as 'loading' | 'waiting' | 'denied' | 'removed' | 'ended' | 'missing'] ?? { icon: null, title: '', hint: '' };
  if (phase === 'loading') return <div className="size-10 animate-spin rounded-full border-4 border-brand/25 border-t-brand" aria-label="Loading" />;
  return (
    <motion.div initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} className="w-full max-w-md rounded-[1.75rem] border border-border bg-surface/80 px-6 py-10 text-center shadow-soft backdrop-blur sm:px-10">
      <span className={clsx('mx-auto inline-flex size-24 items-center justify-center rounded-[2rem]', phase === 'waiting' ? 'bg-brand-soft text-brand' : phase === 'ended' ? 'bg-success-soft text-success' : 'bg-danger-soft text-danger')}>
        {phase === 'waiting' ? (
          <motion.span animate={{ rotate: [0, 180, 180, 360] }} transition={{ repeat: Infinity, duration: 2.4 }}>
            {content.icon}
          </motion.span>
        ) : (
          content.icon
        )}
      </span>
      <h1 className="mt-6 text-2xl font-extrabold text-balance">{content.title}</h1>
      <div className="mt-8 flex flex-wrap justify-center gap-3">
        {phase === 'ended' && endReason !== 'ended-by-me' && (
          <Button onClick={() => void loadMeeting(code)} variant="outline">
            {t.rejoin}
          </Button>
        )}
        <Link href="/app/meet">
          <Button>{t.home}</Button>
        </Link>
      </div>
    </motion.div>
  );
}
