'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { motion } from 'motion/react';
import clsx from 'clsx';
import { CalendarClock, Copy, Keyboard, Link2, Lock, Plus, UserPlus, Video } from 'lucide-react';
import type { MeetingInfo } from '@talkie/contracts';
import { Avatar, Button, TextField } from '@/components/ui/primitives';
import { Dialog, Menu } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { api, ApiError } from '@/lib/api';
import { useI18n } from '@/lib/i18n';
import { dayLabel, timeOf } from '@/lib/chat/strings';
import { conversationTitle, nameOf, useChat } from '@/lib/chat/store';
import { loadProfiles } from '@/lib/chat/engine';
import { realtime } from '@/lib/realtime';

const copy = {
  en: {
    title: 'Meetings for everyone',
    newMeeting: 'New meeting',
    instant: 'Start an instant meeting',
    later: 'Create a meeting for later',
    schedule: 'Schedule a meeting',
    code: 'Enter a code or link',
    join: 'Join',
    upcoming: 'Your meetings',
    none: 'No meetings yet. Create one and share the link.',
    live: 'Live now',
    copy: 'Copy link',
    copied: 'Link copied',
    ready: 'Here is your meeting link',
    name: 'Title',
    namePlaceholder: 'e.g. Weekly team sync',
    starts: 'Starts',
    ends: 'Ends',
    access: 'Who can join without asking',
    open: 'Anyone with the link',
    trusted: 'Invited people',
    restricted: 'Only invited people (others can’t ask)',
    create: 'Create',
    host: 'Host',
    start: 'Join now',
  },
  bn: {
    title: 'সবার জন্য মিটিং',
    newMeeting: 'নতুন মিটিং',
    instant: 'এখনই মিটিং শুরু করুন',
    later: 'পরে ব্যবহারের জন্য মিটিং তৈরি',
    schedule: 'মিটিংয়ের সময় ঠিক করুন',
    code: 'কোড বা লিংক লিখুন',
    join: 'যোগ দিন',
    upcoming: 'আপনার মিটিং',
    none: 'এখনো কোনো মিটিং নেই। একটি তৈরি করে লিংক শেয়ার করুন।',
    live: 'এখন চলছে',
    copy: 'লিংক কপি',
    copied: 'লিংক কপি হয়েছে',
    ready: 'আপনার মিটিং লিংক',
    name: 'শিরোনাম',
    namePlaceholder: 'যেমন: সাপ্তাহিক টিম মিটিং',
    starts: 'শুরু',
    ends: 'শেষ',
    access: 'কে না জিজ্ঞেস করেই যোগ দিতে পারবে',
    open: 'লিংক আছে এমন যে কেউ',
    trusted: 'আমন্ত্রিতরা',
    restricted: 'শুধু আমন্ত্রিতরা (অন্যরা অনুরোধও করতে পারবে না)',
    create: 'তৈরি করুন',
    host: 'হোস্ট',
    start: 'এখন যোগ দিন',
  },
};

const linkOf = (code: string) => `${typeof window === 'undefined' ? '' : window.location.origin}/meet/${code}`;

export default function MeetPage() {
  const { locale } = useI18n();
  const t = copy[locale];
  const router = useRouter();
  const toast = useToast();
  const chat = useChat();
  const [code, setCode] = useState('');
  const [meetings, setMeetings] = useState<MeetingInfo[] | null>(null);
  const [invitations, setInvitations] = useState<MeetingInfo[]>([]);
  const [loadFailed, setLoadFailed] = useState(false);
  const [created, setCreated] = useState<MeetingInfo | null>(null);
  const [scheduling, setScheduling] = useState(false);
  const [busy, setBusy] = useState(false);
  const [inviting, setInviting] = useState<MeetingInfo | null>(null);

  const load = useCallback(() =>
    api<{ meetings: MeetingInfo[]; invitations?: MeetingInfo[] }>('/meet/meetings')
      .then(({ meetings: list, invitations: pending = [] }) => {
        setMeetings(list);
        setInvitations(pending);
        setLoadFailed(false);
        void loadProfiles([...list, ...pending].map((m) => m.hostId));
      })
      .catch(() => setLoadFailed(true)), []);
  useEffect(() => {
    void load();
    const socket = realtime();
    const refresh = (event: { change?: string }) => {
      if (event.change === 'invited' || event.change === 'cancelled') void load();
    };
    socket?.on('meeting:update', refresh);
    window.addEventListener('focus', load);
    return () => {
      socket?.off('meeting:update', refresh);
      window.removeEventListener('focus', load);
    };
  }, [load]);

  const acceptInvitation = async (meeting: MeetingInfo) => {
    try {
      await api(`/meet/meetings/${meeting.code}/invitation/accept`, { method: 'POST', body: {} });
      if (meeting.status === 'live') return router.push(`/meet/${meeting.code}`);
      await load();
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not accept invitation', 'error');
    }
  };

  const invite = async (meeting: MeetingInfo, userId: string) => {
    try {
      await api(`/meet/meetings/${meeting.code}/invitees`, { method: 'POST', body: { userId } });
      setInviting(null);
      toast(locale === 'bn' ? 'আমন্ত্রণ পাঠানো হয়েছে' : 'Invitation sent', 'success');
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not send invitation', 'error');
    }
  };

  const create = async (body: object, open: boolean) => {
    setBusy(true);
    try {
      const { meeting } = await api<{ meeting: MeetingInfo }>('/meet/meetings', { method: 'POST', body });
      if (open) router.push(`/meet/${meeting.code}`);
      else {
        setCreated(meeting);
        void load();
      }
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Error', 'error');
    } finally {
      setBusy(false);
    }
  };

  const joinCode = (event: FormEvent) => {
    event.preventDefault();
    const match = /([a-z]{3}-?[a-z]{4}-?[a-z]{3})/i.exec(code.trim());
    if (!match) return toast(locale === 'bn' ? 'সঠিক মিটিং কোড লিখুন' : 'Enter a valid meeting code', 'error');
    const clean = match[1]!.toLowerCase().replace(/-/g, '');
    router.push(`/meet/${clean.slice(0, 3)}-${clean.slice(3, 7)}-${clean.slice(7)}`);
  };

  const copyLink = (value: string) => void navigator.clipboard.writeText(linkOf(value)).then(() => toast(t.copied, 'success'));

  return (
    <div className="ambient scrollbar-thin h-full overflow-y-auto">
      <div className="mx-auto max-w-5xl px-4 py-10 sm:px-8 lg:py-16">
        <div className="grid items-center gap-10 lg:grid-cols-[1.1fr_1fr]">
          <div>
            <motion.h1 initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} className="text-4xl font-extrabold tracking-tight sm:text-5xl">
              {t.title}
            </motion.h1>
            <div className="mt-8 flex flex-col gap-3 sm:flex-row sm:items-center">
              <Menu
                label={t.newMeeting}
                align="start"
                trigger={(props) => (
                  <Button size="lg" leading={<Video className="size-5" aria-hidden />} loading={busy} {...props}>
                    {t.newMeeting}
                  </Button>
                )}
                items={[
                  { label: t.instant, icon: <Plus />, onSelect: () => void create({ title: '', access: 'open' }, true) },
                  { label: t.later, icon: <Link2 />, onSelect: () => void create({ title: '' }, false) },
                  { label: t.schedule, icon: <CalendarClock />, onSelect: () => setScheduling(true) },
                ]}
              />
              <form onSubmit={joinCode} className="flex flex-1 items-center gap-2">
                <label className="flex h-13 flex-1 items-center gap-2.5 rounded-2xl border border-border-strong bg-surface px-4 focus-within:border-transparent focus-within:ring-1 focus-within:ring-[var(--ring-field)]">
                  <Keyboard className="size-5 text-subtle" aria-hidden />
                  <span className="sr-only">{t.code}</span>
                  <input value={code} onChange={(e) => setCode(e.target.value)} placeholder={t.code} className="h-full min-w-0 flex-1 bg-transparent outline-none placeholder:text-subtle" />
                </label>
                <Button type="submit" variant="ghost" size="lg" disabled={!code.trim()} className={clsx(code.trim() && '!text-brand')}>
                  {t.join}
                </Button>
              </form>
            </div>
            <div className="mt-6 flex flex-wrap items-center gap-2 text-sm font-semibold">
              <span className="inline-flex h-8 items-center gap-1.5 rounded-full bg-success/12 px-3 text-success">
                <Lock className="size-3.5" aria-hidden />
                {locale === 'bn' ? 'এন্ড-টু-এন্ড এনক্রিপ্টেড' : 'End-to-end encrypted'}
              </span>
              <span className="inline-flex h-8 items-center rounded-full bg-surface-2 px-3 text-muted tabular-nums">
                {dayLabel(new Date().toISOString(), locale)} · {timeOf(new Date().toISOString(), locale)}
              </span>
            </div>
          </div>
          {/* Decorative: only where there is room for it. */}
          <div className="hidden md:block">
            <Illustration />
          </div>
        </div>

        {loadFailed && <Button className="mt-6" variant="secondary" onClick={() => void load()}>
          {locale === 'bn' ? 'মিটিং আবার লোড করুন' : 'Retry loading meetings'}
        </Button>}
        {invitations.length > 0 && (
          <section className="mt-12">
            <SectionTitle count={invitations.length}>{locale === 'bn' ? 'আমন্ত্রণ' : 'Invitations'}</SectionTitle>
            <div className="grid gap-4 sm:grid-cols-2">
              {invitations.map((meeting, index) => (
                <MeetingCard
                  key={meeting.id}
                  index={index}
                  meeting={meeting}
                  leading={<Avatar name={nameOf(chat, meeting.hostId, '')} src={chat.profiles[meeting.hostId]?.avatarUrl} size={48} />}
                  meta={meeting.status === 'live' ? <LiveDot label={t.live} /> : nameOf(chat, meeting.hostId, '')}
                  actions={
                    <Button size="sm" className="flex-1" onClick={() => void acceptInvitation(meeting)}>
                      {meeting.status === 'live' ? t.join : locale === 'bn' ? 'গ্রহণ করুন' : 'Accept'}
                    </Button>
                  }
                />
              ))}
            </div>
          </section>
        )}
        {(() => {
          const all = meetings ?? [];
          const live = all.filter((m) => m.status === 'live');
          const rest = all.filter((m) => m.status !== 'live');
          const card = (meeting: MeetingInfo, index: number) => (
            <MeetingCard
              key={meeting.id}
              index={index}
              meeting={meeting}
              leading={
                <span className={clsx('inline-flex size-12 shrink-0 items-center justify-center rounded-2xl', meeting.status === 'live' ? 'bg-success/15 text-success' : 'bg-brand-gradient text-on-brand shadow-[0_8px_20px_-8px_var(--brand)]')}>
                  <Video className="size-5" aria-hidden />
                </span>
              }
              meta={
                meeting.status === 'live' ? (
                  <LiveDot label={`${t.live} · ${meeting.participantCount}`} />
                ) : meeting.scheduledStartAt ? (
                  `${dayLabel(meeting.scheduledStartAt, locale)}, ${timeOf(meeting.scheduledStartAt, locale)}`
                ) : meeting.title ? (
                  <span className="font-mono">{meeting.code}</span>
                ) : locale === 'bn' ? (
                  'যেকোনো সময় যোগ দিন'
                ) : (
                  'Join any time'
                )
              }
              sub={`${t.host}: ${nameOf(chat, meeting.hostId, locale === 'bn' ? 'আপনি' : 'You')}`}
              actions={
                <>
                  <Button size="sm" className="flex-1" onClick={() => router.push(`/meet/${meeting.code}`)}>
                    {t.start}
                  </Button>
                  <Button size="sm" variant="secondary" aria-label={t.copy} title={t.copy} onClick={() => copyLink(meeting.code)}>
                    <Copy className="size-4" aria-hidden />
                  </Button>
                  {(meeting.myRole === 'host' || meeting.myRole === 'cohost') && (
                    <Button size="sm" variant="secondary" aria-label={locale === 'bn' ? 'আমন্ত্রণ' : 'Invite'} title={locale === 'bn' ? 'আমন্ত্রণ' : 'Invite'} onClick={() => setInviting(meeting)}>
                      <UserPlus className="size-4" aria-hidden />
                    </Button>
                  )}
                </>
              }
            />
          );
          return (
            <>
              {live.length > 0 && (
                <section className="mt-12">
                  <SectionTitle count={live.length}>{locale === 'bn' ? 'এখন চলছে' : 'Happening now'}</SectionTitle>
                  <div className="grid gap-4 sm:grid-cols-2">{live.map(card)}</div>
                </section>
              )}
              {rest.length > 0 && (
                <section className="mt-12">
                  <SectionTitle count={rest.length}>{t.upcoming}</SectionTitle>
                  <div className="grid gap-4 sm:grid-cols-2">{rest.map(card)}</div>
                </section>
              )}
              {meetings && !meetings.length && !invitations.length && (
                <div className="mt-16 flex flex-col items-center text-center">
                  <span className="relative inline-flex size-28 items-center justify-center">
                    <span className="absolute inset-0 rounded-full bg-brand-soft/60" />
                    <span className="absolute inset-4 rounded-full bg-brand-soft" />
                    <CalendarClock className="relative size-9 text-brand" aria-hidden />
                    <span className="bg-brand-gradient absolute top-2 right-1 inline-flex size-8 items-center justify-center rounded-full border-[3px] border-bg text-on-brand">
                      <Video className="size-3.5" aria-hidden />
                    </span>
                  </span>
                  <p className="mt-5 text-lg font-bold">{locale === 'bn' ? 'কোনো মিটিং নেই' : 'No meetings yet'}</p>
                </div>
              )}
            </>
          );
        })()}
      </div>

      <Dialog open={!!inviting} onClose={() => setInviting(null)} title={locale === 'bn' ? 'মিটিংয়ে আমন্ত্রণ' : 'Invite to meeting'}>
        <div className="max-h-[55vh] space-y-1 overflow-y-auto px-5 pb-5">
          {Object.values(chat.conversations).filter((item) => item.active && item.peerId).map((item) => (
            <button key={item.id} type="button" onClick={() => inviting && item.peerId && void invite(inviting, item.peerId)} className="flex w-full items-center gap-3 rounded-2xl px-3 py-2.5 text-left font-semibold transition-colors hover:bg-surface-2">
              <Avatar name={conversationTitle(chat, item)} src={item.peerId ? chat.profiles[item.peerId]?.avatarUrl : null} size={40} />
              <span className="truncate">{conversationTitle(chat, item)}</span>
            </button>
          ))}
        </div>
      </Dialog>
      <Dialog open={!!created} onClose={() => setCreated(null)} title={t.ready}>
        {created && (
          <div className="space-y-4 px-5 pb-6">
            <div className="flex items-center gap-2 rounded-2xl bg-surface-2 p-2 pl-4">
              <span className="min-w-0 flex-1 truncate font-mono text-sm">{linkOf(created.code)}</span>
              <Button size="sm" variant="secondary" onClick={() => copyLink(created.code)} leading={<Copy className="size-4" aria-hidden />}>
                {t.copy}
              </Button>
            </div>
            <Button block onClick={() => router.push(`/meet/${created.code}`)}>
              {t.start}
            </Button>
          </div>
        )}
      </Dialog>

      <ScheduleDialog
        open={scheduling}
        onClose={() => setScheduling(false)}
        onCreate={(body) => {
          setScheduling(false);
          void create(body, false);
        }}
      />
    </div>
  );
}

function ScheduleDialog({ open, onClose, onCreate }: { open: boolean; onClose: () => void; onCreate: (body: object) => void }) {
  const { locale } = useI18n();
  const t = copy[locale];
  const local = (date: Date) => new Date(date.getTime() - date.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
  const [title, setTitle] = useState('');
  const [start, setStart] = useState('');
  const [end, setEnd] = useState('');
  const [access, setAccess] = useState<'open' | 'trusted' | 'restricted'>('trusted');
  useEffect(() => {
    if (!open) return;
    const next = new Date(Math.ceil(Date.now() / 1_800_000) * 1_800_000);
    setTitle('');
    setStart(local(next));
    setEnd(local(new Date(next.getTime() + 3_600_000)));
  }, [open]);
  return (
    <Dialog open={open} onClose={onClose} title={t.schedule}>
      <form
        className="space-y-4 px-5 pb-6"
        onSubmit={(event) => {
          event.preventDefault();
          onCreate({ title: title.trim(), access, scheduledStartAt: start ? new Date(start).toISOString() : null, scheduledEndAt: end ? new Date(end).toISOString() : null });
        }}
      >
        <TextField label={t.name} placeholder={t.namePlaceholder} value={title} maxLength={160} onChange={(e) => setTitle(e.target.value)} />
        <div className="grid grid-cols-2 gap-3">
          <TextField label={t.starts} type="datetime-local" value={start} onChange={(e) => setStart(e.target.value)} />
          <TextField label={t.ends} type="datetime-local" value={end} min={start} onChange={(e) => setEnd(e.target.value)} />
        </div>
        <fieldset className="space-y-2">
          <legend className="mb-2 text-sm font-semibold">{t.access}</legend>
          {(['open', 'trusted', 'restricted'] as const).map((value) => (
            <label key={value} className={clsx('flex cursor-pointer items-center gap-3 rounded-2xl border p-3 text-sm', access === value ? 'border-brand bg-brand-soft' : 'border-border')}>
              <input type="radio" name="access" value={value} checked={access === value} onChange={() => setAccess(value)} className="accent-[var(--brand)]" />
              {t[value]}
            </label>
          ))}
        </fieldset>
        <Button type="submit" block>
          {t.create}
        </Button>
      </form>
    </Dialog>
  );
}

function Illustration() {
  const tiles = ['from-amber-400 to-orange-600', 'from-rose-400 to-pink-600', 'from-sky-500 to-cyan-600', 'from-emerald-500 to-teal-600'];
  return (
    <div className="relative mx-auto w-full max-w-md" aria-hidden>
      <div className="absolute -inset-8 rounded-full bg-brand-gradient opacity-20 blur-3xl" />
      <div className="relative grid grid-cols-2 gap-3 rounded-[2rem] bg-[#1f2125] p-3 shadow-float">
        {tiles.map((tone, index) => (
          <motion.div
            key={tone}
            initial={{ opacity: 0, scale: 0.9 }}
            animate={{ opacity: 1, scale: 1 }}
            transition={{ delay: 0.1 + index * 0.08 }}
            className={clsx('relative flex aspect-video items-center justify-center rounded-2xl bg-gradient-to-br', tone, index === 0 && 'ring-[3px] ring-emerald-400')}
          >
            <span className="size-12 rounded-full bg-white/25" />
            {index === 2 && <span className="absolute top-2 left-2 rounded-full bg-amber-400 px-2 py-0.5 text-[0.65rem] font-bold text-black">✋</span>}
          </motion.div>
        ))}
        <div className="col-span-2 flex justify-center gap-2 pt-1">
          {['bg-white/15', 'bg-white/15', 'bg-white/15', 'bg-red-500'].map((tone, index) => (
            <span key={index} className={clsx('h-9 rounded-full', tone, index === 3 ? 'w-14' : 'w-9')} />
          ))}
        </div>
      </div>
    </div>
  );
}

function SectionTitle({ children, count }: { children: React.ReactNode; count?: number }) {
  return (
    <h2 className="mb-4 flex items-center gap-2 px-1 text-xs font-extrabold tracking-[0.08em] text-subtle uppercase">
      {children}
      {count !== undefined && <span className="inline-flex h-5 min-w-5 items-center justify-center rounded-full bg-brand-soft px-1.5 text-[0.7rem] text-brand">{count}</span>}
    </h2>
  );
}

function LiveDot({ label }: { label: string }) {
  return (
    <span className="inline-flex items-center gap-1.5 font-semibold text-success">
      <span className="size-2 animate-pulse rounded-full bg-success" />
      {label}
    </span>
  );
}

/** One meeting: the same height, padding and action row everywhere on the page. */
function MeetingCard({ meeting, leading, meta, sub, actions, index }: { meeting: MeetingInfo; leading: React.ReactNode; meta: React.ReactNode; sub?: string; actions: React.ReactNode; index: number }) {
  return (
    <motion.div
      layout
      initial={{ opacity: 0, y: 10 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ delay: Math.min(index, 8) * 0.04, duration: 0.25 }}
      className={clsx(
        'flex flex-col gap-4 rounded-3xl border bg-surface p-5 shadow-soft transition-shadow hover:shadow-float',
        meeting.status === 'live' ? 'border-success/40' : 'border-border',
      )}
    >
      <div className="flex items-center gap-4">
        {leading}
        <div className="min-w-0 flex-1">
          <p className="truncate font-bold">{meeting.title || meeting.code}</p>
          <p className="mt-0.5 truncate text-sm text-muted">{meta}</p>
          {sub && <p className="mt-0.5 truncate text-xs font-medium text-subtle">{sub}</p>}
        </div>
      </div>
      <div className="flex gap-2">{actions}</div>
    </motion.div>
  );
}
