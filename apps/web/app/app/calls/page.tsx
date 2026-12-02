'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { motion } from 'motion/react';
import clsx from 'clsx';
import { ChevronRight, Copy, Link2, Loader2, MoreVertical, Phone, PhoneIncoming, PhoneMissed, PhoneOutgoing, Trash2, Users, Video } from 'lucide-react';
import type { CallInfo } from '@talkie/contracts';
import { Avatar, Button } from '@/components/ui/primitives';
import { Dialog, Menu } from '@/components/ui/overlay';
import { useToast } from '@/components/ui/toast';
import { api, ApiError, retryTemporary } from '@/lib/api';
import { useI18n } from '@/lib/i18n';
import { loadProfiles, reload } from '@/lib/chat/engine';
import { conversationTitle, nameOf, useChat } from '@/lib/chat/store';
import { dayLabel, timeOf } from '@/lib/chat/strings';
import { startCall, useCall } from '@/lib/call/engine';
import { realtime } from '@/lib/realtime';
import { AccessPicker } from '@/components/meet/access-picker';
import type { MeetingInfo } from '@talkie/contracts';

const copy = {
  en: { title: 'Calls', recent: 'Recent', empty: 'No calls yet', missed: 'Missed', incoming: 'Incoming', outgoing: 'Outgoing', all: 'All', voice: 'Voice call', video: 'Video call', more: 'More', remove: 'Delete from call log', clear: 'Clear call log', clearAsk: 'Clear your call log?', cancel: 'Cancel', clearYes: 'Clear' },
  bn: { title: 'কল', recent: 'সাম্প্রতিক', empty: 'এখনো কোনো কল নেই', missed: 'মিসড', incoming: 'ইনকামিং', outgoing: 'আউটগোয়িং', all: 'সব', voice: 'ভয়েস কল', video: 'ভিডিও কল', more: 'আরও', remove: 'কল লগ থেকে মুছুন', clear: 'কল লগ মুছে ফেলুন', clearAsk: 'পুরো কল লগ মুছবেন?', cancel: 'বাতিল', clearYes: 'মুছুন' },
};

export default function CallsPage() {
  const { locale } = useI18n();
  const t = copy[locale];
  const toast = useToast();
  const chat = useChat();
  const active = useCall((s) => s.session);
  const [calls, setCalls] = useState<CallInfo[] | null>(null);
  const [filter, setFilter] = useState<'all' | 'missed'>('all');
  const [loadFailed, setLoadFailed] = useState(false);
  const [retry, setRetry] = useState(0);
  const [linking, setLinking] = useState(false);
  const [link, setLink] = useState<string | null>(null);
  const [linkMeeting, setLinkMeeting] = useState<{ code: string; access: MeetingInfo['access'] } | null>(null);
  const [clearing, setClearing] = useState(false);
  // Deleting only hides calls from my own log; the other person keeps theirs.
  const hide = async (body: { ids?: string[]; all?: boolean }) => {
    try {
      await api('/meet/calls/hide', { method: 'POST', body });
      setCalls((list) => (body.all ? (list ?? []).filter((c) => c.state === 'ringing' || c.state === 'active') : (list ?? []).filter((c) => !body.ids?.includes(c.id))));
    } catch (error) {
      toast(error instanceof ApiError ? error.message : 'Something went wrong', 'error');
    }
  };

  /** "Create call link": a meeting link anyone invited can open, ready to copy. */
  const createLink = async () => {
    setLinking(true);
    try {
      const { meeting } = await api<{ meeting: { code: string; access: MeetingInfo['access'] } }>('/meet/meetings', { method: 'POST', body: { title: '', access: 'trusted' } });
      setLinkMeeting({ code: meeting.code, access: meeting.access });
      setLink(`${window.location.origin}/meet/${meeting.code}`);
    } catch {
      toast(locale === 'bn' ? 'লিংক তৈরি করা যায়নি' : 'Couldn’t create the link', 'error');
    } finally {
      setLinking(false);
    }
  };

  useEffect(() => {
    if (!chat.ready) return;
    const socket = realtime();
    const refresh = () => setRetry((value) => value + 1);
    socket?.on('call:ended', refresh);
    socket?.on('connect', refresh);
    window.addEventListener('focus', refresh);
    return () => {
      socket?.off('call:ended', refresh);
      socket?.off('connect', refresh);
      window.removeEventListener('focus', refresh);
    };
  }, [chat.ready]);

  useEffect(() => {
    if (!chat.ready) return;
    let cancelled = false;
    retryTemporary(() => api<{ calls: CallInfo[] }>('/meet/calls'))
      .then(({ calls: list }) => {
        if (cancelled) return;
        setCalls(list);
        setLoadFailed(false);
        void loadProfiles(list.flatMap((c) => c.participants.map((p) => p.userId)));
      })
      .catch(() => { if (!cancelled) setLoadFailed(true); });
    return () => { cancelled = true; };
  }, [chat.ready, active?.phase, retry]);

  const me = chat.me?.userId;
  const missed = (call: CallInfo) => call.initiatorId !== me && call.participants.find((p) => p.userId === me)?.state === 'missed';
  const list = (calls ?? []).filter((call) => filter === 'all' || missed(call));

  return (
    <div className="flex h-full">
      <section className="flex h-full w-full flex-col border-r border-border bg-surface md:w-[380px] lg:w-[420px]">
        <div className="flex h-[4.25rem] shrink-0 items-center justify-between gap-3 px-5 pt-2">
          <h1 className="text-2xl font-extrabold tracking-tight">{t.title}</h1>
          <Menu
            label={t.more}
            trigger={(props) => (
              <button type="button" aria-label={t.more} title={t.more} {...props} className="inline-flex size-10 items-center justify-center rounded-full bg-surface-2 text-muted transition-colors hover:text-text">
                <MoreVertical className="size-5" aria-hidden />
              </button>
            )}
            items={[{ label: t.clear, icon: <Trash2 />, danger: true, hidden: !calls?.length, onSelect: () => setClearing(true) }]}
          />
        </div>
        <div className="flex gap-2 px-4 pt-2 pb-3" role="tablist">
          {(['all', 'missed'] as const).map((value) => (
            <button key={value} role="tab" aria-selected={filter === value} onClick={() => setFilter(value)} className={clsx('h-8 rounded-full px-3.5 text-sm font-semibold', filter === value ? 'bg-brand-soft text-brand' : 'bg-surface-2 text-muted hover:text-text')}>
              {t[value]}
            </button>
          ))}
        </div>
        <div className="scrollbar-thin flex-1 overflow-y-auto px-2 pb-4">
          <button
            onClick={() => void createLink()}
            disabled={linking}
            className="mx-1 mb-2 flex w-[calc(100%-0.5rem)] items-center gap-3.5 rounded-2xl border border-border bg-bg/40 p-3.5 text-left transition-colors hover:bg-surface-2"
          >
            <span className="bg-brand-gradient inline-flex size-11 shrink-0 items-center justify-center rounded-[0.9rem] text-on-brand">
              {linking ? <Loader2 className="size-5 animate-spin" aria-hidden /> : <Link2 className="size-5" aria-hidden />}
            </span>
            <span className="min-w-0 flex-1 truncate font-bold">{locale === 'bn' ? 'কল লিংক তৈরি করুন' : 'Create call link'}</span>
            <ChevronRight className="size-4 shrink-0 text-subtle" aria-hidden />
          </button>
          {loadFailed && <button className="block mx-auto mt-6 text-brand" onClick={() => { setLoadFailed(false); setRetry((value) => value + 1); }}>
            {locale === 'bn' ? 'কল আবার লোড করুন' : 'Retry loading calls'}
          </button>}
          {calls === null && !loadFailed && <div className="mx-auto mt-10 size-8 animate-spin rounded-full border-[3px] border-brand/25 border-t-brand" />}
          {list.map((call) => {
            const conversation = call.conversationId ? chat.conversations[call.conversationId] : undefined;
            const other = call.participants.find((p) => p.userId !== me)?.userId ?? call.initiatorId;
            const title = conversation ? conversationTitle(chat, conversation) : nameOf(chat, other);
            const wasMissed = missed(call);
            const Arrow = wasMissed ? PhoneMissed : call.initiatorId === me ? PhoneOutgoing : PhoneIncoming;
            const seconds = call.answeredAt && call.endedAt ? Math.round((new Date(call.endedAt).getTime() - new Date(call.answeredAt).getTime()) / 1000) : 0;
            return (
              <motion.div key={call.id} layout className="flex items-center gap-3 rounded-2xl px-3 py-2.5 hover:bg-surface-2">
                {conversation?.group ? (
                  <span className="inline-flex size-12 items-center justify-center rounded-full bg-gradient-to-br from-amber-500 to-orange-600 text-white">
                    <Users className="size-5" aria-hidden />
                  </span>
                ) : (
                  <Avatar name={title} src={chat.profiles[other]?.avatarUrl} size={48} />
                )}
                <Link href={call.conversationId ? `/app?c=${call.conversationId}` : '/app'} className="min-w-0 flex-1">
                  <span className={clsx('block truncate font-semibold', wasMissed && 'text-danger')}>{title}</span>
                  <span className="flex min-w-0 items-center gap-1.5 truncate text-sm text-muted">
                    <Arrow className={clsx('size-4', wasMissed ? 'text-danger' : 'text-success')} aria-hidden />
                    {dayLabel(call.createdAt, locale)}, {timeOf(call.createdAt, locale)}
                    {seconds > 0 && ` · ${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`}
                  </span>
                </Link>
                {call.conversationId && (
                  <button aria-label={call.media === 'video' ? t.video : t.voice} title={call.media === 'video' ? t.video : t.voice} className="inline-flex size-10 shrink-0 items-center justify-center rounded-full bg-brand-soft text-brand transition hover:brightness-110" onClick={async () => {
                    const id = call.conversationId!;
                    if (!conversation && !await reload(id)) {
                      toast(locale === 'bn' ? 'চ্যাটটি পাওয়া যাচ্ছে না' : 'This chat is unavailable', 'error');
                      return;
                    }
                    const error = await startCall(id, call.media);
                    if (error) toast(error, 'error');
                  }}>
                    {call.media === 'video' ? <Video className="size-[1.1rem]" /> : <Phone className="size-[1.1rem]" />}
                  </button>
                )}
                {call.state !== 'ringing' && call.state !== 'active' && (
                  <Menu
                    label={t.more}
                    trigger={(props) => (
                      <button type="button" aria-label={t.more} title={t.more} {...props} className="-mr-1 inline-flex size-8 shrink-0 items-center justify-center rounded-full text-subtle transition-colors hover:bg-surface-3 hover:text-text">
                        <MoreVertical className="size-4" aria-hidden />
                      </button>
                    )}
                    items={[{ label: t.remove, icon: <Trash2 />, danger: true, onSelect: () => void hide({ ids: [call.id] }) }]}
                  />
                )}
              </motion.div>
            );
          })}
          {calls !== null && !list.length && (
            <div className="px-8 py-16 text-center">
              <span className="mx-auto inline-flex size-20 items-center justify-center rounded-[1.6rem] bg-brand-soft text-brand">
                <Phone className="size-9" aria-hidden />
              </span>
              <p className="mt-6 font-bold">{t.empty}</p>
            </div>
          )}
        </div>
      </section>
      <section className="ambient hidden flex-1 flex-col items-center justify-center px-10 text-center md:flex">
        <span className="bg-brand-gradient inline-flex size-24 items-center justify-center rounded-[2rem] text-on-brand shadow-float">
          <Phone className="size-11" aria-hidden />
        </span>
      </section>
      <Dialog open={clearing} onClose={() => setClearing(false)} title={t.clearAsk}>
        <div className="grid grid-cols-2 gap-3 px-5 pb-6">
          <Button variant="secondary" block onClick={() => setClearing(false)}>{t.cancel}</Button>
          <Button block className="!bg-danger !text-white" onClick={() => { setClearing(false); void hide({ all: true }); }}>{t.clearYes}</Button>
        </div>
      </Dialog>
      <Dialog open={!!link} onClose={() => setLink(null)} title={locale === 'bn' ? 'কল লিংক' : 'Call link'}>
        <div className="space-y-4 px-5 pb-6">
          <div className="flex items-center gap-2 rounded-2xl bg-surface-2 p-2 pl-4">
            <span className="min-w-0 flex-1 truncate font-mono text-sm">{link}</span>
            <Button
              size="sm"
              variant="secondary"
              leading={<Copy className="size-4" aria-hidden />}
              onClick={() => void navigator.clipboard.writeText(link ?? '').then(() => toast(locale === 'bn' ? 'লিংক কপি হয়েছে' : 'Link copied', 'success'))}
            >
              {locale === 'bn' ? 'কপি' : 'Copy'}
            </Button>
          </div>
          {linkMeeting && (
            <AccessPicker
              value={linkMeeting.access}
              onChange={(access) =>
                void api(`/meet/meetings/${linkMeeting.code}`, { method: 'PATCH', body: { access } })
                  .then(() => setLinkMeeting({ ...linkMeeting, access }))
                  .catch(() => toast(locale === 'bn' ? 'কিছু একটা সমস্যা হয়েছে' : 'Something went wrong', 'error'))
              }
            />
          )}
        </div>
      </Dialog>
    </div>
  );
}
