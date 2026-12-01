'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { motion } from 'motion/react';
import clsx from 'clsx';
import { CalendarClock, CalendarPlus, Copy, Keyboard, Link2, Lock, Plus, UserPlus, Video } from 'lucide-react';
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

  const all = [...(meetings ?? [])].sort((a, b) => {
    const live = Number(b.status === 'live') - Number(a.status === 'live');
    if (live) return live;
    if (!a.scheduledStartAt || !b.scheduledStartAt) return a.scheduledStartAt ? -1 : b.scheduledStartAt ? 1 : 0;
    return a.scheduledStartAt.localeCompare(b.scheduledStartAt);
  });
  const today = new Date().toDateString();
  const timeLabel = (meeting: MeetingInfo) => {
    if (meeting.status === 'live') return locale === 'bn' ? 'এখন' : 'Now';
    if (!meeting.scheduledStartAt) return locale === 'bn' ? 'লিংক' : 'Link';
    return new Date(meeting.scheduledStartAt).toDateString() === today ? timeOf(meeting.scheduledStartAt, locale) : dayLabel(meeting.scheduledStartAt, locale);
  };

  return (
    <div className="scrollbar-thin h-full overflow-y-auto">
      <div className="mx-auto grid max-w-6xl gap-8 px-4 pt-6 pb-16 sm:px-8 lg:grid-cols-[minmax(300px,380px)_1fr] lg:gap-12 lg:pt-12">
        {/* Left: the ways in. Stays in view on wide screens. */}
        <div className="flex flex-col gap-4 lg:sticky lg:top-12 lg:self-start">
          <div className="flex items-center justify-between gap-3">
            <h1 className="text-3xl font-extrabold tracking-tight">{locale === 'bn' ? 'মিট' : 'Meet'}</h1>
            <span className="inline-flex h-7 items-center gap-1.5 rounded-full bg-success/12 px-3 text-xs font-bold text-success">
              <Lock className="size-3.5" aria-hidden />
              E2EE
            </span>
          </div>
          <div className="flex gap-2.5">
            <Menu
              label={t.newMeeting}
              align="start"
              trigger={(props) => (
                <Button size="lg" block leading={<Video className="size-5" aria-hidden />} loading={busy} {...props}>
                  {t.newMeeting}
                </Button>
              )}
              items={[
                { label: t.instant, icon: <Plus />, onSelect: () => void create({ title: '', access: 'open' }, true) },
                { label: t.later, icon: <Link2 />, onSelect: () => void create({ title: '' }, false) },
                { label: t.schedule, icon: <CalendarClock />, onSelect: () => setScheduling(true) },
              ]}
            />
            <button
              type="button"
              onClick={() => setScheduling(true)}
              aria-label={t.schedule}
              title={t.schedule}
              className="inline-flex size-13 shrink-0 items-center justify-center rounded-2xl border border-border bg-surface text-text transition-colors hover:bg-surface-2"
            >
              <CalendarPlus className="size-5" aria-hidden />
            </button>
          </div>
          <form onSubmit={joinCode} className="flex h-13 items-center gap-2.5 rounded-full border border-border bg-surface py-1.5 pr-1.5 pl-4 focus-within:ring-1 focus-within:ring-[var(--ring-field)]">
            <Keyboard className="size-5 shrink-0 text-subtle" aria-hidden />
            <label htmlFor="meet-code" className="sr-only">{t.code}</label>
            <input id="meet-code" value={code} onChange={(e) => setCode(e.target.value)} placeholder={t.code} autoComplete="off" className="h-full min-w-0 flex-1 bg-transparent outline-none placeholder:text-subtle" />
            <button type="submit" disabled={!code.trim()} className="h-10 shrink-0 rounded-full bg-brand-soft px-5 text-sm font-extrabold text-brand transition disabled:opacity-50">
              {t.join}
            </button>
          </form>
          {loadFailed && (
            <Button variant="secondary" onClick={() => void load()}>
              {locale === 'bn' ? 'মিটিং আবার লোড করুন' : 'Retry loading meetings'}
            </Button>
          )}
        </div>

        {/* Right: invitations, then the meetings on a timeline. */}
        <div className="min-w-0">
          {invitations.length > 0 && (
            <section className="mb-10">
              <SectionTitle count={invitations.length}>{locale === 'bn' ? 'আমন্ত্রণ' : 'Invitations'}</SectionTitle>
              <div className="grid gap-3">
                {invitations.map((meeting) => (
                  <motion.div key={meeting.id} layout initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} className={clsx('flex items-center gap-3.5 rounded-2xl border bg-surface p-3.5', meeting.status === 'live' ? 'border-success/40' : 'border-border')}>
                    <Avatar name={nameOf(chat, meeting.hostId, '')} src={chat.profiles[meeting.hostId]?.avatarUrl} size={44} />
                    <div className="min-w-0 flex-1">
                      <p className="truncate font-bold">{meeting.title || meeting.code}</p>
                      <p className={clsx('truncate text-sm font-semibold', meeting.status === 'live' ? 'text-success' : 'text-subtle')}>
                        {nameOf(chat, meeting.hostId, '')}
                        {meeting.status === 'live' ? ` · ${t.live}` : meeting.scheduledStartAt ? ` · ${dayLabel(meeting.scheduledStartAt, locale)}, ${timeOf(meeting.scheduledStartAt, locale)}` : ''}
                      </p>
                    </div>
                    <Button size="sm" className="shrink-0 !rounded-full" onClick={() => void acceptInvitation(meeting)}>
                      {meeting.status === 'live' ? t.join : locale === 'bn' ? 'গ্রহণ করুন' : 'Accept'}
                    </Button>
                  </motion.div>
                ))}
              </div>
            </section>
          )}

          {all.length > 0 && (
            <section>
              <SectionTitle count={all.length}>{locale === 'bn' ? 'মিটিং' : 'Meetings'}</SectionTitle>
              <ol className="grid">
                {all.map((meeting, index) => {
                  const live = meeting.status === 'live';
                  const mine = meeting.myRole === 'host' || meeting.myRole === 'cohost';
                  return (
                    <motion.li
                      key={meeting.id}
                      initial={{ opacity: 0, y: 8 }}
                      animate={{ opacity: 1, y: 0 }}
                      transition={{ delay: Math.min(index, 8) * 0.035 }}
                      className="grid grid-cols-[2.75rem_1.25rem_1fr] items-stretch"
                    >
                      <span className={clsx('truncate pt-5 text-xs font-extrabold tabular-nums', live ? 'text-success' : 'text-subtle')}>{timeLabel(meeting)}</span>
                      <span className="relative flex justify-center" aria-hidden>
                        <span className="absolute inset-y-0 w-0.5 bg-border" />
                        <span className={clsx('relative mt-[1.4rem] size-3 rounded-full border-2 border-bg', live ? 'bg-success ring-4 ring-success/25' : 'bg-surface-3')} />
                      </span>
                      <div className="min-w-0 py-1.5 pl-2">
                        <div
                          role="link"
                          tabIndex={0}
                          onClick={() => router.push(`/meet/${meeting.code}`)}
                          onKeyDown={(event) => event.key === 'Enter' && router.push(`/meet/${meeting.code}`)}
                          className={clsx(
                            'flex cursor-pointer items-center gap-3 rounded-2xl border p-3.5 pl-4 transition-colors focus-visible:outline-2 focus-visible:outline-[var(--brand)]',
                            live ? 'border-success/40 bg-success/[0.06] hover:bg-success/10' : 'border-border bg-surface hover:bg-surface-2',
                          )}
                        >
                          <div className="min-w-0 flex-1">
                            <p className="truncate font-bold">{meeting.title || meeting.code}</p>
                            <p className={clsx('truncate text-sm font-semibold', live ? 'text-success' : 'text-subtle')}>
                              {live
                                ? `${t.live} · ${meeting.participantCount}`
                                : meeting.scheduledStartAt
                                  ? `${dayLabel(meeting.scheduledStartAt, locale)}, ${timeOf(meeting.scheduledStartAt, locale)}`
                                  : locale === 'bn' ? 'যেকোনো সময় যোগ দিন' : 'Join any time'}
                              {meeting.hostId !== chat.me?.userId && ` · ${nameOf(chat, meeting.hostId, '')}`}
                            </p>
                          </div>
                          {live ? (
                            <Button size="sm" className="shrink-0 !rounded-full !bg-success !text-[#04150c] !shadow-none" onClick={(event) => (event.stopPropagation(), router.push(`/meet/${meeting.code}`))}>
                              {t.join}
                            </Button>
                          ) : (
                            <div className="flex shrink-0 gap-1.5">
                              <button type="button" aria-label={t.copy} title={t.copy} onClick={(event) => (event.stopPropagation(), copyLink(meeting.code))} className="inline-flex size-9 items-center justify-center rounded-full bg-surface-2 text-muted transition-colors hover:text-text">
                                <Link2 className="size-4" aria-hidden />
                              </button>
                              {mine && (
                                <button type="button" aria-label={locale === 'bn' ? 'আমন্ত্রণ' : 'Invite'} title={locale === 'bn' ? 'আমন্ত্রণ' : 'Invite'} onClick={(event) => (event.stopPropagation(), setInviting(meeting))} className="inline-flex size-9 items-center justify-center rounded-full bg-surface-2 text-muted transition-colors hover:text-text">
                                  <UserPlus className="size-4" aria-hidden />
                                </button>
                              )}
                            </div>
                          )}
                        </div>
                      </div>
                    </motion.li>
                  );
                })}
              </ol>
            </section>
          )}

          {meetings && !meetings.length && !invitations.length && (
            <div className="flex flex-col items-center py-16 text-center lg:items-start lg:text-left">
              <span className="relative inline-flex size-24 items-center justify-center">
                <span className="absolute inset-0 rounded-full bg-brand-soft/60" />
                <span className="absolute inset-3.5 rounded-full bg-brand-soft" />
                <CalendarClock className="relative size-8 text-brand" aria-hidden />
              </span>
              <p className="mt-5 text-lg font-bold">{locale === 'bn' ? 'কোনো মিটিং নেই' : 'No meetings yet'}</p>
            </div>
          )}
        </div>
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


function SectionTitle({ children, count }: { children: React.ReactNode; count?: number }) {
  return (
    <h2 className="mb-4 flex items-center gap-2 px-1 text-xs font-extrabold tracking-[0.08em] text-subtle uppercase">
      {children}
      {count !== undefined && <span className="inline-flex h-5 min-w-5 items-center justify-center rounded-full bg-brand-soft px-1.5 text-[0.7rem] text-brand">{count}</span>}
    </h2>
  );
}



