'use client';

import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { motion } from 'motion/react';
import clsx from 'clsx';
import { CalendarClock, CalendarPlus, Check, Copy, EyeOff, UserCheck, Keyboard, Link2, MessageSquarePlus, MoreVertical, Pencil, Plus, Trash2, UserPlus, Video, X } from 'lucide-react';
import type { MeetingInfo } from '@talkie/contracts';
import { Avatar, Button, Switch, TextField } from '@/components/ui/primitives';
import { Dialog, Menu } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { EmptyState } from '@/components/ui/empty-state';
import { api, ApiError } from '@/lib/api';
import { useI18n } from '@/lib/i18n';
import { dayLabel, timeOf } from '@/lib/chat/strings';
import { conversationTitle, nameOf, useChat } from '@/lib/chat/store';
import { loadProfiles } from '@/lib/chat/engine';
import { realtime } from '@/lib/realtime';
import { AccessPicker } from '@/components/meet/access-picker';
import { ShareMeetingInChat } from '@/components/meet/share-in-chat';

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
    shareInChat: 'Share in chat',
    copied: 'Link copied',
    ready: 'Here is your meeting link',
    meetingCreated: 'Meeting created',
    createMeeting: 'Create Meeting',
    invite: 'Invite',
    name: 'Title',
    namePlaceholder: 'e.g. Weekly team sync',
    starts: 'Starts',
    ends: 'Ends',
    anytime: 'No set time',
    anytimeNote: 'Invited people can join any time',
    access: 'Who can join without asking',
    open: 'Anyone with the link',
    openNote: 'No one waits to be let in',
    trusted: 'Only invited people',
    trustedNote: 'Others with the link ask to join',
    restricted: 'Only invited people, no one else',
    restrictedNote: 'Others can’t even ask',
    whoJoins: 'Who can join',
    hide: 'Remove from my list',
    hideAsk: 'Remove from your list?',
    hideBody: 'You stay invited and can still join with the link.',
    declineAsk: 'Decline this invitation?',
    declineBody: 'To join later, the host will have to let you in.',
    cancel: 'Cancel',
    yesRemove: 'Remove',
    create: 'Create',
    host: 'Host',
    start: 'Join now',
    edit: 'Edit meeting',
    save: 'Save',
    remove: 'Delete meeting',
    removeAsk: 'Delete this meeting?',
    removeBody: 'The link stops working. If the meeting is on, everyone in it leaves.',
    decline: 'Decline',
    leave: 'Remove from my list',
    more: 'More',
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
    shareInChat: 'চ্যাটে শেয়ার করুন',
    copied: 'লিংক কপি হয়েছে',
    ready: 'আপনার মিটিং লিংক',
    meetingCreated: 'মিটিং তৈরি হয়েছে',
    createMeeting: 'মিটিং তৈরি করুন',
    invite: 'আমন্ত্রণ',
    name: 'শিরোনাম',
    namePlaceholder: 'যেমন: সাপ্তাহিক টিম মিটিং',
    starts: 'শুরু',
    ends: 'শেষ',
    anytime: 'নির্দিষ্ট সময় নেই',
    anytimeNote: 'আমন্ত্রিতরা যেকোনো সময় ঢুকতে পারবে',
    access: 'কে অনুমতি ছাড়া ঢুকতে পারবে',
    open: 'লিংক থাকলেই যে কেউ',
    openNote: 'কাউকে অপেক্ষা করতে হবে না',
    trusted: 'শুধু আমন্ত্রিতরা',
    trustedNote: 'লিংক পাওয়া অন্যরা অনুমতি চাইবে',
    restricted: 'শুধু আমন্ত্রিতরা, আর কেউ না',
    restrictedNote: 'অন্যরা অনুমতিও চাইতে পারবে না',
    whoJoins: 'কে ঢুকতে পারবে',
    hide: 'আমার তালিকা থেকে সরান',
    hideAsk: 'তালিকা থেকে সরাবেন?',
    hideBody: 'আমন্ত্রণ থাকবে, লিংক দিয়ে আগের মতোই ঢুকতে পারবেন।',
    declineAsk: 'আমন্ত্রণ প্রত্যাখ্যান করবেন?',
    declineBody: 'পরে ঢুকতে চাইলে হোস্টের অনুমতি লাগবে।',
    cancel: 'বাতিল',
    yesRemove: 'সরান',
    create: 'তৈরি করুন',
    host: 'হোস্ট',
    start: 'এখন যোগ দিন',
    edit: 'মিটিং এডিট করুন',
    save: 'সেভ করুন',
    remove: 'মিটিং মুছুন',
    removeAsk: 'মিটিংটি মুছবেন?',
    removeBody: 'লিংকটি আর কাজ করবে না। মিটিং চলতে থাকলে সবাই বের হয়ে যাবে।',
    decline: 'প্রত্যাখ্যান',
    leave: 'আমার তালিকা থেকে সরান',
    more: 'আরও',
  },
};

const linkOf = (code: string) => `${typeof window === 'undefined' ? '' : window.location.origin}/meet/${code}`;
type MeetingDraft = { code: string; token: string; access: MeetingInfo['access']; inviteeIds: string[] };

export default function MeetPage() {
  const { locale } = useI18n();
  const t = copy[locale];
  const router = useRouter();
  const toast = useToast();
  const chat = useChat();
  const [code, setCode] = useState('');
  const [meetings, setMeetings] = useState<MeetingInfo[] | null>(null);
  const [invitations, setInvitations] = useState<MeetingInfo[]>([]);
  const [recentMeeting, setRecentMeeting] = useState<MeetingInfo | null>(null);
  const loadRequest = useRef(0);
  const [loadFailed, setLoadFailed] = useState(false);
  const [created, setCreated] = useState<MeetingInfo | null>(null);
  const [draft, setDraft] = useState<MeetingDraft | null>(null);
  const [draftInvitees, setDraftInvitees] = useState<string[] | null>(null);
  const [scheduling, setScheduling] = useState(false);
  const [busy, setBusy] = useState(false);
  const [inviting, setInviting] = useState<MeetingInfo | null>(null);
  const [editing, setEditing] = useState<MeetingInfo | null>(null);
  const [removing, setRemoving] = useState<MeetingInfo | null>(null);
  const [hiding, setHiding] = useState<MeetingInfo | null>(null);
  const [sharing, setSharing] = useState<MeetingInfo | null>(null);
  const [declining, setDeclining] = useState<MeetingInfo | null>(null);
  const [accessFor, setAccessFor] = useState<MeetingInfo | null>(null);

  const load = useCallback(async () => {
    const request = ++loadRequest.current;
    try {
      const { meetings: list, invitations: pending = [], recentMeeting: recent = null } =
        await api<{ meetings: MeetingInfo[]; invitations?: MeetingInfo[]; recentMeeting?: MeetingInfo | null }>('/meet/meetings');
      if (request !== loadRequest.current) return;
      setMeetings(list);
      setInvitations(pending);
      setRecentMeeting(recent);
      setLoadFailed(false);
      void loadProfiles([...list, ...pending, ...(recent ? [recent] : [])].map((m) => m.hostId));
    } catch {
      if (request === loadRequest.current) setLoadFailed(true);
    }
  }, []);
  useEffect(() => {
    void load();
    const socket = realtime();
    const refresh = (event: { change?: string; userId?: string }) => {
      if (event.change === 'invited' || event.change === 'cancelled' || event.change === 'updated' || event.change === 'declined'
        || (event.change === 'joined' && event.userId === chat.me?.userId)) void load();
    };
    const admitted = (event: { state?: string }) => { if (event.state === 'admitted') void load(); };
    socket?.on('meeting:update', refresh);
    socket?.on('meeting:admission', admitted);
    window.addEventListener('focus', load);
    return () => {
      socket?.off('meeting:update', refresh);
      socket?.off('meeting:admission', admitted);
      window.removeEventListener('focus', load);
      loadRequest.current++;
    };
  }, [load, chat.me?.userId]);

  const acceptInvitation = async (meeting: MeetingInfo) => {
    try {
      await api(`/meet/meetings/${meeting.code}/invitation/accept`, { method: 'POST', body: {} });
      if (meeting.status === 'live') return router.push(`/meet/${meeting.code}`);
      await load();
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not accept invitation', 'error');
    }
  };

  const declineInvitation = async (meeting: MeetingInfo) => {
    try {
      await api(`/meet/meetings/${meeting.code}/invitation/decline`, { method: 'POST', body: {} });
      setInvitations((list) => list.filter((m) => m.id !== meeting.id));
      setMeetings((list) => list?.filter((m) => m.id !== meeting.id) ?? null);
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not decline', 'error');
    }
  };

  const update = async (meeting: MeetingInfo, body: object) => {
    try {
      await api(`/meet/meetings/${meeting.code}`, { method: 'PATCH', body });
      setEditing(null);
      toast(locale === 'bn' ? 'মিটিং আপডেট হয়েছে' : 'Meeting updated', 'success');
      void load();
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not update the meeting', 'error');
    }
  };

  const hideMeeting = async (meeting: MeetingInfo) => {
    setHiding(null);
    try {
      await api(`/meet/meetings/${meeting.code}/hide`, { method: 'POST', body: {} });
      setMeetings((list) => list?.filter((m) => m.id !== meeting.id) ?? null);
      setRecentMeeting((recent) => recent?.id === meeting.id ? null : recent);
      void load();
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Something went wrong', 'error');
    }
  };

  // The host changes who walks straight in; opening it up lets in anyone already waiting.
  const changeAccess = async (meeting: MeetingInfo, access: MeetingInfo['access']) => {
    try {
      await api(`/meet/meetings/${meeting.code}`, { method: 'PATCH', body: { access } });
      if (access === 'open' && meeting.status === 'live') await api(`/meet/meetings/${meeting.code}/admit-all`, { method: 'POST', body: {} }).catch(() => {});
      const next = { ...meeting, access };
      setMeetings((list) => list?.map((m) => (m.id === next.id ? next : m)) ?? null);
      setRecentMeeting((recent) => recent?.id === next.id ? next : recent);
      setCreated((value) => (value?.id === next.id ? next : value));
      setAccessFor((value) => (value?.id === next.id ? next : value));
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Something went wrong', 'error');
    }
  };

  const remove = async (meeting: MeetingInfo) => {
    try {
      await api(`/meet/meetings/${meeting.code}`, { method: 'DELETE' });
      setRemoving(null);
      setMeetings((list) => list?.filter((m) => m.id !== meeting.id) ?? null);
      setRecentMeeting((recent) => recent?.id === meeting.id ? null : recent);
      toast(locale === 'bn' ? 'মিটিং মুছে ফেলা হয়েছে' : 'Meeting deleted', 'success');
      void load();
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not delete the meeting', 'error');
    }
  };

  const invite = async (meeting: MeetingInfo, userId: string) => {
    try {
      const invited = meeting.inviteeIds.includes(userId);
      await api(`/meet/meetings/${meeting.code}/invitees${invited ? `/${userId}` : ''}`, invited ? { method: 'DELETE' } : { method: 'POST', body: { userId } });
      // The host can take an invitation back from the same list.
      const next = { ...meeting, inviteeIds: invited ? meeting.inviteeIds.filter((id) => id !== userId) : [...meeting.inviteeIds, userId] };
      setInviting(next);
      setMeetings((list) => list?.map((m) => (m.id === next.id ? next : m)) ?? null);
      setRecentMeeting((recent) => recent?.id === next.id ? next : recent);
      toast(invited ? (locale === 'bn' ? 'আমন্ত্রণ ফেরত নেওয়া হয়েছে' : 'Invitation withdrawn') : locale === 'bn' ? 'আমন্ত্রণ পাঠানো হয়েছে' : 'Invitation sent', 'success');
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not update the invitation', 'error');
    }
  };

  const create = async (body: object, open: boolean) => {
    setBusy(true);
    try {
      const { meeting } = await api<{ meeting: MeetingInfo }>('/meet/meetings', { method: 'POST', body });
      if (open) router.push(`/meet/${meeting.code}`);
      else {
        setDraft(null);
        setDraftInvitees(null);
        setCreated(meeting);
        void load();
      }
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Error', 'error');
    } finally {
      setBusy(false);
    }
  };

  const prepareLink = async () => {
    setBusy(true);
    try {
      const { code, token } = await api<{ code: string; token: string }>('/meet/meetings/draft', { method: 'POST' });
      setDraft({ code, token, access: 'trusted', inviteeIds: [] });
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Could not prepare a meeting link', 'error');
    } finally {
      setBusy(false);
    }
  };

  const closeLink = useCallback(() => {
    if (busy) return;
    setDraft(null);
    setCreated(null);
    setDraftInvitees(null);
  }, [busy]);

  const closeInvitePicker = useCallback(() => {
    setDraftInvitees(null);
    setInviting(null);
  }, []);

  const applyInvitees = () => {
    if (draftInvitees === null) return;
    setDraft((previous) => previous && { ...previous, inviteeIds: draftInvitees });
    closeInvitePicker();
  };

  const joinCode = (event: FormEvent) => {
    event.preventDefault();
    const match = /([a-z]{3}-?[a-z]{4}-?[a-z]{3})/i.exec(code.trim());
    if (!match) return toast(locale === 'bn' ? 'সঠিক মিটিং কোড লিখুন' : 'Enter a valid meeting code', 'error');
    const clean = match[1]!.toLowerCase().replace(/-/g, '');
    router.push(`/meet/${clean.slice(0, 3)}-${clean.slice(3, 7)}-${clean.slice(7)}`);
  };

  const copyLink = async (value: string) => {
    try {
      await navigator.clipboard.writeText(linkOf(value));
      toast(t.copied, 'success');
    } catch {
      toast(locale === 'bn' ? 'লিংক কপি করা যায়নি' : 'Could not copy the link', 'error');
    }
  };
  const linkCode = draft?.code ?? created?.code;
  const contacts = Object.values(chat.conversations).filter((item) => item.active && item.peerId && item.peerId !== chat.me?.userId);

  const latest = meetings?.find((meeting) => meeting.id === recentMeeting?.id) ?? recentMeeting;
  const pending = invitations.filter((meeting) => meeting.id !== latest?.id);
  const all = (meetings ?? []).filter((meeting) => meeting.id !== latest?.id).sort((a, b) => {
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

  const renderMeeting = (meeting: MeetingInfo, index: number, recentlyJoined = false) => {
    const live = meeting.status === 'live';
    const mine = meeting.myRole === 'host' || meeting.myRole === 'cohost';
    const host = meeting.hostId === chat.me?.userId;
    const more = (
      <span onClick={(event) => event.stopPropagation()} onKeyDown={(event) => event.stopPropagation()}>
        <Menu
          label={t.more}
          trigger={(props) => (
            <button type="button" aria-label={t.more} title={t.more} {...props} className="inline-flex size-9 items-center justify-center rounded-full bg-surface-2 text-muted transition-colors hover:text-text">
              <MoreVertical className="size-4" aria-hidden />
            </button>
          )}
          items={host
            ? [
                { label: t.shareInChat, icon: <MessageSquarePlus />, onSelect: () => setSharing(meeting) },
                { label: t.edit, icon: <Pencil />, onSelect: () => setEditing(meeting) },
                { label: t.whoJoins, icon: <UserCheck />, onSelect: () => setAccessFor(meeting) },
                { label: t.remove, icon: <Trash2 />, danger: true, onSelect: () => setRemoving(meeting) },
              ]
            : [
                { label: t.shareInChat, icon: <MessageSquarePlus />, onSelect: () => setSharing(meeting) },
                ...(chat.me && meeting.inviteeIds.includes(chat.me.userId)
                  ? [{ label: t.hide, icon: <EyeOff />, danger: true, onSelect: () => setHiding(meeting) }]
                  : []),
              ]}
        />
      </span>
    );
    return (
      <motion.li
        key={meeting.id}
        initial={{ opacity: 0, y: 8 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ delay: Math.min(index, 8) * 0.035 }}
        className="grid grid-cols-[2.75rem_1.25rem_minmax(0,1fr)] items-stretch"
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
            onKeyDown={(event) => event.currentTarget === event.target && event.key === 'Enter' && router.push(`/meet/${meeting.code}`)}
            className={clsx(
              'flex cursor-pointer flex-col gap-3 rounded-3xl border p-4 transition-colors focus-visible:outline-2 focus-visible:outline-[var(--brand)]',
              live ? 'border-success/40 bg-success/[0.06] hover:bg-success/10' : 'border-border bg-surface hover:bg-surface-2',
            )}
          >
            <div className="flex items-start gap-3.5">
            <span
              className={clsx(
                'inline-flex size-11 shrink-0 items-center justify-center rounded-2xl',
                live ? 'bg-success text-[#04150c]' : meeting.scheduledStartAt ? 'bg-brand-soft text-brand' : 'bg-surface-2 text-muted',
              )}
              aria-hidden
            >
              {live ? <Video className="size-5" /> : meeting.scheduledStartAt ? <CalendarClock className="size-5" /> : <Link2 className="size-5" />}
            </span>
            <div className="min-w-0 flex-1">
              <div className="flex items-start gap-2">
                <p className="line-clamp-2 min-w-0 flex-1 font-bold leading-snug break-words">{meeting.title || meeting.code}</p>
                {more}
              </div>
              <p className={clsx('mt-0.5 text-sm font-semibold break-words', live ? 'text-success' : 'text-subtle')}>
                {live
                  ? `${t.live} · ${meeting.participantCount}`
                  : meeting.scheduledStartAt
                    ? `${dayLabel(meeting.scheduledStartAt, locale)}, ${timeOf(meeting.scheduledStartAt, locale)}`
                    : locale === 'bn' ? 'যেকোনো সময় যোগ দিন' : 'Join any time'}
                {meeting.hostId !== chat.me?.userId && ` · ${nameOf(chat, meeting.hostId, '')}`}
              </p>
              {meeting.title && <p className="mt-0.5 truncate font-mono text-xs text-subtle">{meeting.code}</p>}
            </div>
            </div>
            {/* The actions side by side, equal width, under the whole card. */}
            <div className="grid auto-cols-fr grid-flow-col gap-2">
                {(live || recentlyJoined) && (
                  <button type="button" onClick={(event) => (event.stopPropagation(), router.push(`/meet/${meeting.code}`))} className={clsx('inline-flex h-10 min-w-0 items-center justify-center gap-1.5 rounded-2xl px-2 text-sm font-bold transition-opacity hover:opacity-90',
                    live ? 'bg-success text-[#04150c]' : 'bg-brand-soft text-brand')}>
                    <Video className="size-4 shrink-0" aria-hidden />
                    <span className="truncate">{t.join}</span>
                  </button>
                )}
                <button type="button" onClick={(event) => (event.stopPropagation(), copyLink(meeting.code))} className="inline-flex h-10 min-w-0 items-center justify-center gap-1.5 rounded-2xl bg-surface-2 px-2 text-sm font-bold text-text transition-colors hover:bg-surface-3">
                  <Link2 className="size-4 shrink-0" aria-hidden />
                  <span className="truncate">{t.copy}</span>
                </button>
                {mine && (
                  <button type="button" onClick={(event) => (event.stopPropagation(), setInviting(meeting))} className="inline-flex h-10 min-w-0 items-center justify-center gap-1.5 rounded-2xl bg-surface-2 px-2 text-sm font-bold text-text transition-colors hover:bg-surface-3">
                    <UserPlus className="size-4 shrink-0" aria-hidden />
                    <span className="truncate">{locale === 'bn' ? 'আমন্ত্রণ' : 'Invite'}</span>
                  </button>
                )}
              </div>
          </div>
        </div>
      </motion.li>
    );
  };

  return (
    <div className="scrollbar-thin h-full overflow-y-auto">
      <ShareMeetingInChat meeting={sharing} onClose={() => setSharing(null)} />
      <div className="mx-auto grid max-w-6xl grid-cols-1 gap-8 px-4 pt-6 pb-16 sm:px-8 lg:grid-cols-[minmax(300px,380px)_minmax(0,1fr)] lg:gap-12 lg:pt-12">
        {/* Left: the ways in. Stays in view on wide screens. */}
        <div className="flex flex-col gap-4 lg:sticky lg:top-12 lg:self-start">
          <h1 className="text-3xl font-extrabold tracking-tight">{locale === 'bn' ? 'মিট' : 'Meet'}</h1>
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
                { label: t.instant, icon: <Plus />, onSelect: () => void create({ title: '', access: 'open', instant: true }, true) },
                { label: t.later, icon: <Link2 />, onSelect: () => void prepareLink() },
                { label: t.schedule, icon: <CalendarClock />, onSelect: () => setScheduling(true) },
              ]}
            />
            <Button
              type="button"
              variant="outline"
              size="lg"
              onClick={() => setScheduling(true)}
              aria-label={t.schedule}
              title={t.schedule}
              leading={<CalendarPlus className="size-5" aria-hidden />}
              className="shrink-0 px-3 text-sm sm:px-4 [&>span]:hidden min-[380px]:[&>span]:inline"
            >
              {locale === 'bn' ? 'সময় ঠিক করুন' : 'Schedule'}
            </Button>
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

        {/* Right: the last joined meeting, invitations, then the rest of the timeline. */}
        <div className="min-w-0">
          {latest && (
            <section className="mb-8">
              <SectionTitle>{locale === 'bn' ? 'সর্বশেষ যোগ দিয়েছেন' : 'Last joined'}</SectionTitle>
              <ol className="grid">{renderMeeting(latest, 0, true)}</ol>
            </section>
          )}
          {pending.length > 0 && (
            <section className="mb-10">
              <SectionTitle count={pending.length}>{locale === 'bn' ? 'আমন্ত্রণ' : 'Invitations'}</SectionTitle>
              <div className="grid gap-3">
                {pending.map((meeting) => (
                  <motion.div key={meeting.id} layout initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} className={clsx('flex items-center gap-3.5 rounded-2xl border bg-surface p-3.5', meeting.status === 'live' ? 'border-success/40' : 'border-border')}>
                    <Avatar name={nameOf(chat, meeting.hostId, '')} src={chat.profiles[meeting.hostId]?.avatarUrl} size={44} />
                    <div className="min-w-0 flex-1">
                      <p className="truncate font-bold">{meeting.title || meeting.code}</p>
                      <p className={clsx('truncate text-sm font-semibold', meeting.status === 'live' ? 'text-success' : 'text-subtle')}>
                        {nameOf(chat, meeting.hostId, '')}
                        {meeting.status === 'live' ? ` · ${t.live}` : meeting.scheduledStartAt ? ` · ${dayLabel(meeting.scheduledStartAt, locale)}, ${timeOf(meeting.scheduledStartAt, locale)}` : ''}
                      </p>
                    </div>
                    <div className="flex shrink-0 items-center gap-1.5">
                      <button type="button" aria-label={t.decline} title={t.decline} onClick={() => setDeclining(meeting)} className="inline-flex size-9 items-center justify-center rounded-full bg-surface-2 text-muted transition-colors hover:bg-danger-soft hover:text-danger">
                        <X className="size-4" aria-hidden />
                      </button>
                      <Button size="sm" className="!rounded-full" onClick={() => void acceptInvitation(meeting)}>
                        {meeting.status === 'live' ? t.join : locale === 'bn' ? 'গ্রহণ করুন' : 'Accept'}
                      </Button>
                    </div>
                  </motion.div>
                ))}
              </div>
            </section>
          )}

          {all.length > 0 && (
            <section>
              <SectionTitle count={all.length}>{locale === 'bn' ? 'মিটিং' : 'Meetings'}</SectionTitle>
              <ol className="grid">
                {all.map((meeting, index) => renderMeeting(meeting, index))}
              </ol>
            </section>
          )}

          {meetings && !latest && !all.length && !pending.length && (
            <EmptyState kind="meet" title={locale === 'bn' ? 'কোনো মিটিং নেই' : 'No meetings yet'} />
          )}
        </div>
      </div>

      <Dialog open={!!inviting || draftInvitees !== null} onClose={closeInvitePicker} title={locale === 'bn' ? 'মিটিংয়ে আমন্ত্রণ' : 'Invite to meeting'}>
        <div className="max-h-[55vh] space-y-1 overflow-y-auto px-5 pb-5">
          {!contacts.length && <p className="p-2 text-sm text-muted">{locale === 'bn' ? 'কোনো চ্যাট নেই' : 'No chats available'}</p>}
          {contacts.map((item) => {
            const userId = item.peerId!;
            const name = conversationTitle(chat, item);
            const selected = (draftInvitees ?? inviting?.inviteeIds)?.includes(userId) ?? false;
            return (
              <button key={item.id} type="button" aria-pressed={selected} disabled={draftInvitees !== null && !selected && draftInvitees.length >= 500} onClick={() => {
                if (draftInvitees !== null) {
                  setDraftInvitees((previous) => previous && (previous.includes(userId)
                    ? previous.filter((id) => id !== userId)
                    : [...previous, userId]));
                } else if (inviting) void invite(inviting, userId);
              }} className="flex w-full items-center gap-3 rounded-2xl px-3 py-2.5 text-left font-semibold transition-colors hover:bg-surface-2 disabled:opacity-50">
                <Avatar name={name} src={chat.profiles[userId]?.avatarUrl} size={40} />
                <span className="min-w-0 flex-1 truncate">{name}</span>
                {selected ? (
                  <span className="inline-flex shrink-0 items-center gap-1 rounded-full bg-success-soft px-2.5 py-1 text-xs font-extrabold text-success">
                    <Check className="size-3.5" aria-hidden />
                    {draftInvitees !== null ? (locale === 'bn' ? 'নির্বাচিত' : 'Selected') : (locale === 'bn' ? 'আমন্ত্রিত' : 'Invited')}
                  </span>
                ) : (
                  <UserPlus className="size-4 shrink-0 text-subtle" aria-hidden />
                )}
              </button>
            );
          })}
        </div>
        {draftInvitees !== null && (
          <div className="px-5 pb-5">
            <Button block onClick={applyInvitees}>{locale === 'bn' ? 'ঠিক আছে' : 'Done'}</Button>
          </div>
        )}
      </Dialog>
      <Dialog open={!!linkCode && draftInvitees === null} onClose={closeLink} title={created ? t.meetingCreated : t.ready}>
        {linkCode && (
          <div className="min-h-0 space-y-4 overflow-y-auto px-5 pb-6">
            <div className="grid grid-cols-[minmax(0,1fr)_auto_auto] items-center gap-2">
              <span className="select-all rounded-xl bg-surface-2 px-3 py-2.5 text-sm [overflow-wrap:anywhere]">{linkOf(linkCode)}</span>
              <Button size="sm" variant="secondary" className="min-h-11 !px-3" aria-label={t.copy} title={t.copy} onClick={() => void copyLink(linkCode)}>
                <Copy className="size-4" aria-hidden />
              </Button>
              <Button size="sm" variant="secondary" className="min-h-11" disabled={busy} aria-haspopup="dialog" onClick={() => {
                if (created) {
                  setCreated(null);
                  setInviting(created);
                } else if (draft) setDraftInvitees(draft.inviteeIds);
              }}>
                {draft?.inviteeIds.length ? `${t.invite} (${draft.inviteeIds.length})` : t.invite}
              </Button>
            </div>
            {draft && (
              <>
                <AccessPicker compact disabled={busy} value={draft.access} onChange={(access) => setDraft((previous) => previous && { ...previous, access })} />
                <div className="flex flex-wrap justify-end gap-2">
                  <Button variant="secondary" disabled={busy} onClick={closeLink}>{t.cancel}</Button>
                  <Button loading={busy} onClick={() => void create({ draftToken: draft.token, access: draft.access, inviteeIds: draft.inviteeIds }, false)}>
                    {t.createMeeting}
                  </Button>
                </div>
              </>
            )}
            {created && <Button block onClick={() => router.push(`/meet/${created.code}`)}>{t.start}</Button>}
          </div>
        )}
      </Dialog>

      <Dialog open={!!accessFor} onClose={() => setAccessFor(null)} title={t.whoJoins}>
        {accessFor && (
          <div className="space-y-4 px-5 pb-6">
            <AccessPicker label={false} value={accessFor.access} onChange={(access) => void changeAccess(accessFor, access)} />
            <Button block variant="secondary" onClick={() => setAccessFor(null)}>{locale === 'bn' ? 'ঠিক আছে' : 'Done'}</Button>
          </div>
        )}
      </Dialog>
      <Dialog open={!!hiding} onClose={() => setHiding(null)} title={t.hideAsk}>
        <div className="space-y-5 px-5 pb-6">
          <p className="font-semibold text-muted">{t.hideBody}</p>
          <div className="grid grid-cols-2 gap-3">
            <Button variant="secondary" block onClick={() => setHiding(null)}>{t.cancel}</Button>
            <Button block variant="danger" onClick={() => hiding && void hideMeeting(hiding)}>{t.yesRemove}</Button>
          </div>
        </div>
      </Dialog>
      <Dialog open={!!declining} onClose={() => setDeclining(null)} title={t.declineAsk}>
        <div className="space-y-5 px-5 pb-6">
          <p className="font-semibold text-muted">{t.declineBody}</p>
          <div className="grid grid-cols-2 gap-3">
            <Button variant="secondary" block onClick={() => setDeclining(null)}>{t.cancel}</Button>
            <Button block variant="danger" onClick={() => { const m = declining; setDeclining(null); if (m) void declineInvitation(m); }}>{t.decline}</Button>
          </div>
        </div>
      </Dialog>
      <ScheduleDialog open={!!editing} meeting={editing} onClose={() => setEditing(null)} onCreate={(body) => editing && void update(editing, body)} />
      <Dialog open={!!removing} onClose={() => setRemoving(null)} title={t.removeAsk}>
        <div className="space-y-5 px-5 pb-6">
          <p className="font-semibold text-muted">{t.removeBody}</p>
          <div className="grid grid-cols-2 gap-3">
            <Button variant="secondary" block onClick={() => setRemoving(null)}>{locale === 'bn' ? 'বাতিল' : 'Cancel'}</Button>
            <Button block variant="danger" onClick={() => removing && void remove(removing)}>{locale === 'bn' ? 'মুছুন' : 'Delete'}</Button>
          </div>
        </div>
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

function ScheduleDialog({ open, onClose, onCreate, meeting }: { open: boolean; onClose: () => void; onCreate: (body: object) => void; meeting?: MeetingInfo | null }) {
  const { locale } = useI18n();
  const t = copy[locale];
  const local = (date: Date) => new Date(date.getTime() - date.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
  const [title, setTitle] = useState('');
  const [start, setStart] = useState('');
  const [anytime, setAnytime] = useState(false);
  const [access, setAccess] = useState<'open' | 'trusted' | 'restricted'>('trusted');
  useEffect(() => {
    if (!open) return;
    if (meeting) {
      setTitle(meeting.title);
      setStart(meeting.scheduledStartAt ? local(new Date(meeting.scheduledStartAt)) : local(new Date(Math.ceil(Date.now() / 1_800_000) * 1_800_000)));
      setAnytime(!meeting.scheduledStartAt);
      setAccess(meeting.access);
      return;
    }
    const next = new Date(Math.ceil(Date.now() / 1_800_000) * 1_800_000);
    setTitle('');
    setStart(local(next));
    setAnytime(false);
    setAccess('trusted');
  }, [open, meeting]);
  return (
    <Dialog open={open} onClose={onClose} title={meeting ? t.edit : t.schedule}>
      <form
        className="space-y-4 px-5 pb-6"
        onSubmit={(event) => {
          event.preventDefault();
          // No end time: a meeting lasts as long as people stay in it.
          onCreate({ title: title.trim(), access, scheduledStartAt: !anytime && start ? new Date(start).toISOString() : null, scheduledEndAt: null });
        }}
      >
        <TextField label={t.name} placeholder={t.namePlaceholder} value={title} maxLength={160} onChange={(e) => setTitle(e.target.value)} />
        <div className="flex items-center gap-3 rounded-2xl bg-surface-2 p-3">
          <span className="min-w-0 flex-1">
            <span className="block text-sm font-bold">{t.anytime}</span>
            <span className="block text-xs font-semibold text-subtle">{t.anytimeNote}</span>
          </span>
          <Switch checked={anytime} onChange={setAnytime} label={t.anytime} />
        </div>
        {!anytime && <TextField label={t.starts} type="datetime-local" value={start} onChange={(e) => setStart(e.target.value)} />}
        <AccessPicker value={access} onChange={setAccess} />
        <Button type="submit" block>
          {meeting ? t.save : t.create}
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




