'use client';

import { useEffect, useMemo, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import {
  BarChart3,
  Captions,
  Check,
  CircleDot,
  Copy,
  Hand,
  Info,
  LayoutGrid,
  LogOut,
  MessageSquare,
  Maximize2,
  Minimize2,
  Mic,
  MicOff,
  MonitorUp,
  MoreVertical,
  PhoneOff,
  PictureInPicture2,
  Pin,
  Radio,
  Send,
  Shapes,
  ShieldCheck,
  SmilePlus,
  Sparkles,
  ThumbsUp,
  UserCheck,
  UserX,
  Users,
  Video,
  VideoOff,
  X,
  MessageSquarePlus,
} from 'lucide-react';
import { Track, type Participant } from 'livekit-client';
import { Avatar, Button, Switch } from '@/components/ui/primitives';
import { Dialog, Menu } from '@/components/ui/overlay';
import { ShareMeetingInChat } from './share-in-chat';
import { Gallery, VideoTile } from '@/components/call/video-tile';
import { AudioOutputButton } from '@/components/call/audio-output';
import Link from 'next/link';
import type { MeetingParticipantInfo } from '@talkie/contracts';
import { useI18n } from '@/lib/i18n';
import { nameOf, useChat } from '@/lib/chat/store';
import { timeOf } from '@/lib/chat/strings';
import * as meet from '@/lib/meet/engine';
import { AccessPicker } from './access-picker';
import { useMeet, type Layout } from '@/lib/meet/engine';

const REACTIONS = ['💖', '👍', '🎉', '👏', '😂', '😮', '😢', '🤔', '👎'];

const copy = {
  en: {
    people: 'People',
    chat: 'In-call messages',
    activities: 'Activities',
    controls: 'Host controls',
    info: 'Meeting details',
    mic: 'Microphone',
    cam: 'Camera',
    present: 'Present now',
    stopPresent: 'Stop presenting',
    presentElse: 'Present something else',
    sharingNow: 'You’re sharing your screen',
    stopSharing: 'Stop sharing',
    morePeople: '{n} more people',
    react: 'Send a reaction',
    hand: 'Raise hand',
    lower: 'Lower hand',
    more: 'More options',
    pin: 'Pin for me',
    unpin: 'Unpin',
    leave: 'Leave call',
    endAll: 'End the call for everyone',
    layout: 'Change layout',
    blur: 'Blur background',
    auto: 'Auto',
    tiled: 'Tiled',
    spotlight: 'Spotlight',
    sidebar: 'Sidebar',
    adjustView: 'Adjust view',
    fullScreen: 'Full screen',
    exitFullScreen: 'Exit full screen',
    presenting: 'presenting',
    autoNote: 'Picks the best view for you',
    tiledNote: 'Everyone in equal tiles',
    spotlightNote: 'Only the speaker or pinned person',
    sidebarNote: 'Speaker large, others beside',
    tilesLabel: 'Tiles',
    tilesNote: 'Most people shown at once',
    hideNoVideo: 'Hide tiles without video',
    done: 'Done',
    waiting: 'Waiting to join',
    admit: 'Admit',
    deny: 'Deny',
    admitAll: 'Admit all',
    inMeeting: 'In the meeting',
    host: 'Host',
    cohost: 'Co-host',
    muteAll: 'Mute everyone',
    mute: 'Mute',
    stopVideo: 'Turn off camera',
    remove: 'Remove from the call',
    makeCohost: 'Make co-host',
    removeCohost: 'Remove co-host',
    lowerHand: 'Lower hand',
    you: 'You',
    send: 'Send',
    message: 'Send a message',
    chatOff: 'The host turned off chat',
    polls: 'Polls',
    qa: 'Q&A',
    breakouts: 'Breakout rooms',
    recording: 'Recording',
    streaming: 'Live streaming',
    newPoll: 'Start a poll',
    question: 'Question',
    options: 'Options (one per line)',
    multiple: 'Allow multiple answers',
    launch: 'Launch',
    close: 'End poll',
    voters: '{n} voted',
    ask: 'Ask a question',
    anonymous: 'Ask anonymously',
    answered: 'Answered',
    hide: 'Hide',
    rooms: 'Number of rooms',
    minutes: 'Minutes (optional)',
    openRooms: 'Open rooms',
    closeRooms: 'Close rooms',
    broadcast: 'Message all rooms',
    returnMain: 'Return to main call',
    inRoom: 'You are in {room}',
    startRecording: 'Start recording',
    stopRecording: 'Stop recording',
    startStream: 'Start streaming',
    stopStream: 'Stop streaming',
    rtmp: 'Stream address (RTMP URL with key)',
    recordingNow: 'Recording',
    streamingNow: 'Live',
    hostManagement: 'Host management',
    allowShare: 'Share their screen',
    allowChat: 'Send chat messages',
    allowReactions: 'Send reactions',
    allowUnmute: 'Turn on their microphone',
    allowVideo: 'Turn on their video',
    lock: 'Lock the meeting',
    shareInChat: 'Share in chat',
    access: 'Meeting access',
    open: 'Open: anyone with the link',
    trusted: 'Trusted: invited people join, others ask',
    restricted: 'Restricted: invited people only',
    joinInfo: 'Joining info',
    copy: 'Copy joining info',
    copied: 'Copied',
    alone: 'You’re the only one here',
    leaveTitle: 'Leave meeting?',
    leaveNote: "You can just leave the call if you don't want to end it for everyone else",
    leaveOnly: 'Just leave the meeting',
    back: 'Go back',
    endAsk: 'End meeting for everyone?',
    wantsJoin: '{name} wants to join',
    manyWantJoin: '{n} people want to join',
    view: 'View',
    endYes: 'End meeting for everyone',
    cancel: 'Cancel',
  },
  bn: {
    people: 'অংশগ্রহণকারী',
    chat: 'কলের মেসেজ',
    activities: 'কার্যক্রম',
    controls: 'হোস্ট কন্ট্রোল',
    info: 'মিটিংয়ের তথ্য',
    mic: 'মাইক্রোফোন',
    cam: 'ক্যামেরা',
    present: 'স্ক্রিন শেয়ার',
    stopPresent: 'শেয়ার বন্ধ',
    presentElse: 'অন্য কিছু শেয়ার করুন',
    sharingNow: 'আপনি স্ক্রিন শেয়ার করছেন',
    stopSharing: 'শেয়ার বন্ধ করুন',
    morePeople: 'আরও {n} জন',
    react: 'রিঅ্যাকশন পাঠান',
    hand: 'হাত তুলুন',
    lower: 'হাত নামান',
    more: 'আরও',
    pin: 'আমার জন্য পিন করুন',
    unpin: 'পিন সরান',
    leave: 'কল ছাড়ুন',
    endAll: 'সবার জন্য কল শেষ করুন',
    layout: 'লেআউট বদলান',
    blur: 'ব্যাকগ্রাউন্ড ঝাপসা',
    auto: 'অটো',
    tiled: 'টাইল',
    spotlight: 'স্পটলাইট',
    sidebar: 'সাইডবার',
    adjustView: 'ভিউ বদলান',
    fullScreen: 'পুরো স্ক্রিনে দেখুন',
    exitFullScreen: 'পুরো স্ক্রিন থেকে বের হন',
    presenting: 'স্ক্রিন দেখাচ্ছেন',
    autoNote: 'আপনার জন্য সবচেয়ে ভালো ভিউ',
    tiledNote: 'সবাই সমান টাইলে',
    spotlightNote: 'শুধু যিনি কথা বলছেন বা পিন করা',
    sidebarNote: 'বক্তা বড়, বাকিরা পাশে',
    tilesLabel: 'টাইল',
    tilesNote: 'একসাথে সর্বোচ্চ কতজন দেখাবে',
    hideNoVideo: 'ভিডিও ছাড়া টাইল লুকান',
    done: 'হয়ে গেছে',
    waiting: 'যোগ দেওয়ার অপেক্ষায়',
    admit: 'ঢুকতে দিন',
    deny: 'নাকচ',
    admitAll: 'সবাইকে ঢুকতে দিন',
    inMeeting: 'মিটিংয়ে আছেন',
    host: 'হোস্ট',
    cohost: 'কো-হোস্ট',
    muteAll: 'সবাইকে মিউট',
    mute: 'মিউট',
    stopVideo: 'ক্যামেরা বন্ধ',
    remove: 'কল থেকে সরান',
    makeCohost: 'কো-হোস্ট বানান',
    removeCohost: 'কো-হোস্ট থেকে সরান',
    lowerHand: 'হাত নামান',
    you: 'আপনি',
    send: 'পাঠান',
    message: 'মেসেজ লিখুন',
    chatOff: 'হোস্ট চ্যাট বন্ধ রেখেছেন',
    polls: 'পোল',
    qa: 'প্রশ্নোত্তর',
    breakouts: 'ব্রেকআউট রুম',
    recording: 'রেকর্ডিং',
    streaming: 'লাইভ স্ট্রিমিং',
    newPoll: 'পোল শুরু করুন',
    question: 'প্রশ্ন',
    options: 'বিকল্প (প্রতি লাইনে একটি)',
    multiple: 'একাধিক উত্তর',
    launch: 'চালু করুন',
    close: 'পোল শেষ',
    voters: '{n} জন ভোট দিয়েছেন',
    ask: 'প্রশ্ন করুন',
    anonymous: 'নাম ছাড়া জিজ্ঞেস করুন',
    answered: 'উত্তর দেওয়া হয়েছে',
    hide: 'লুকান',
    rooms: 'রুমের সংখ্যা',
    minutes: 'মিনিট (ঐচ্ছিক)',
    openRooms: 'রুম খুলুন',
    closeRooms: 'রুম বন্ধ করুন',
    broadcast: 'সব রুমে মেসেজ',
    returnMain: 'মূল কলে ফিরুন',
    inRoom: 'আপনি {room}-এ আছেন',
    startRecording: 'রেকর্ডিং শুরু',
    stopRecording: 'রেকর্ডিং বন্ধ',
    startStream: 'স্ট্রিমিং শুরু',
    stopStream: 'স্ট্রিমিং বন্ধ',
    rtmp: 'স্ট্রিম ঠিকানা (RTMP URL ও কী)',
    recordingNow: 'রেকর্ড হচ্ছে',
    streamingNow: 'লাইভ',
    hostManagement: 'হোস্ট ম্যানেজমেন্ট',
    allowShare: 'স্ক্রিন শেয়ার করা',
    allowChat: 'চ্যাট মেসেজ পাঠানো',
    allowReactions: 'রিঅ্যাকশন পাঠানো',
    allowUnmute: 'মাইক্রোফোন চালু করা',
    allowVideo: 'ভিডিও চালু করা',
    lock: 'মিটিং লক করুন',
    shareInChat: 'চ্যাটে শেয়ার করুন',
    access: 'মিটিংয়ে প্রবেশ',
    open: 'খোলা: লিংক আছে এমন যে কেউ',
    trusted: 'বিশ্বস্ত: আমন্ত্রিতরা সরাসরি, অন্যরা অনুরোধ করবে',
    restricted: 'সীমিত: শুধু আমন্ত্রিতরা',
    joinInfo: 'যোগদানের তথ্য',
    copy: 'যোগদানের তথ্য কপি',
    copied: 'কপি হয়েছে',
    alone: 'এখানে শুধু আপনি আছেন',
    leaveTitle: 'মিটিং ছেড়ে যাবেন?',
    leaveNote: 'সবার জন্য মিটিং শেষ করতে না চাইলে শুধু কল ছেড়ে যেতে পারেন।',
    leaveOnly: 'শুধু মিটিং ছেড়ে যান',
    back: 'ফিরে যান',
    endAsk: 'সবার জন্য মিটিং শেষ করবেন?',
    wantsJoin: '{name} যোগ দিতে চান',
    manyWantJoin: '{n} জন যোগ দিতে চান',
    view: 'দেখুন',
    endYes: 'সবার জন্য মিটিং শেষ করুন',
    cancel: 'বাতিল',
  },
};

type T = (typeof copy)['en'];

export function MeetingRoom() {
  const { locale } = useI18n();
  const t = copy[locale];
  const state = useMeet();
  const chat = useChat();
  const { room, meeting, panel } = state;
  const stage = useRef<HTMLDivElement>(null);
  const [clock, setClock] = useState(() => new Date());
  const phone = usePhone();
  const [leaveStep, setLeaveStep] = useState<'choose' | 'confirm' | null>(null);
  const [shareOptions, setShareOptions] = useState(false);
  const [viewOpen, setViewOpen] = useState(false);
  useEffect(() => meet.loadView(), []);
  const canShare = typeof navigator !== 'undefined' && !!navigator.mediaDevices?.getDisplayMedia;
  const presentation = () => {
    if (state.screenChanging) return;
    if (state.screenOn) setShareOptions(true);
    else {
      setShareOptions(false);
      void meet.changeScreenShare(true);
    }
  };
  useEffect(() => {
    const timer = setInterval(() => setClock(new Date()), 15_000);
    return () => clearInterval(timer);
  }, []);
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if ((event.target as HTMLElement).matches('input, textarea')) return;
      if ((event.ctrlKey || event.metaKey) && event.key === 'd') {
        event.preventDefault();
        void meet.toggleMic();
      }
      if ((event.ctrlKey || event.metaKey) && event.key === 'e') {
        event.preventDefault();
        void meet.toggleCam();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);
  if (!room || !meeting)
    return (
      <div className="fixed inset-0 grid place-items-center bg-[#0d1215]">
        <span className="size-10 animate-spin rounded-full border-4 border-white/20 border-t-white" aria-label="Loading" />
      </div>
    );
  const host = meeting.myRole !== 'participant';
  const waiting = state.participants.filter((p) => p.admission === 'waiting').length;
  const hands = new Set(state.participants.filter((p) => p.handRaisedAt).map((p) => p.userId));
  const time = new Intl.DateTimeFormat(locale === 'bn' ? 'bn-BD' : 'en-GB', { hour: 'numeric', minute: '2-digit' }).format(clock);
  const count = room.remoteParticipants.size + 1;
  const knocking = state.participants.filter((p) => p.admission === 'waiting');

  return (
    <div className="fixed inset-0 flex flex-col bg-[#0d1215] text-white">
      {/* Top: what this meeting is, and the way back to the app. On phones People and Chat live up here. */}
      <header className="relative z-30 flex shrink-0 items-center gap-1.5 px-2 pt-[max(0.5rem,env(safe-area-inset-top))] pb-1 sm:gap-2 sm:px-5 sm:pt-3">
        <div className="flex min-w-0 flex-1 items-center gap-2 pl-1 text-sm font-semibold">
          {meeting.recording && (
            <span className="inline-flex shrink-0 items-center gap-1.5 rounded-full bg-red-500/90 px-2.5 py-1 text-xs font-bold">
              <CircleDot className="size-3.5 animate-pulse" aria-hidden />
              {meeting.recording.kind === 'recording' ? t.recordingNow : t.streamingNow}
            </span>
          )}
          <span className="truncate">{meeting.title || meeting.code}</span>
          <span className="hidden shrink-0 text-white/55 tabular-nums sm:inline">· {time}</span>
          {state.inBreakout && (
            <button onClick={() => void meet.returnToMain()} className="shrink-0 rounded-full bg-white/15 px-3 py-1 text-xs font-bold hover:bg-white/25">
              {t.returnMain}
            </button>
          )}
        </div>
        {phone && (
          <>
            <PanelButton label={t.people} panel="people" badge={host ? waiting : 0}>
              <Users className="size-5" />
            </PanelButton>
            <PanelButton label={t.chat} panel="chat" badge={state.unreadChat}>
              <MessageSquare className="size-5" />
            </PanelButton>
          </>
        )}
        <Link
          href="/app/meet"
          aria-label={locale === 'bn' ? 'ছোট করুন' : 'Minimize'}
          title={locale === 'bn' ? 'ছোট করুন' : 'Minimize'}
          className="inline-flex h-10 shrink-0 items-center gap-2 rounded-full bg-white/10 px-3 text-sm font-semibold transition hover:bg-white/20"
        >
          <Minimize2 className="size-4" aria-hidden />
          <span className="hidden sm:inline">{locale === 'bn' ? 'ছোট করুন' : 'Minimize'}</span>
        </Link>
      </header>

      <div className="relative flex min-h-0 flex-1">
        <div ref={stage} className="relative flex min-w-0 flex-1 flex-col">
          <Stage t={t} hands={hands} />
          <Reactions />
        </div>
        <AnimatePresence>{panel && <SidePanel t={t} />}</AnimatePresence>
      </div>

      {/* Bottom: the call controls in the middle; on wider screens the panels on the right. */}
      <footer className="relative z-30 flex shrink-0 items-center gap-2 px-2 pt-2 pb-[max(0.75rem,env(safe-area-inset-bottom))] sm:px-5">
        {!phone && <div className="hidden min-w-0 flex-1 lg:block" />}
        <div className="flex min-w-0 flex-1 items-center justify-center gap-2 sm:gap-2.5 lg:flex-none">
          <Round label={t.mic} off={!state.micOn} onClick={() => void meet.toggleMic()}>
            {state.micOn ? <Mic className="size-5" /> : <MicOff className="size-5" />}
          </Round>
          <Round label={t.cam} off={!state.camOn} onClick={() => void meet.toggleCam()}>
            {state.camOn ? <Video className="size-5" /> : <VideoOff className="size-5" />}
          </Round>
          {!phone && <AudioOutputButton room={state.room} className="inline-flex size-12 items-center justify-center rounded-full bg-white/12 transition hover:bg-white/20" />}
          {!phone && (canShare || state.screenOn) && (
            <Round label={state.screenOn ? t.sharingNow : t.present} on={state.screenOn} onClick={presentation}>
              <MonitorUp className="size-5" />
            </Round>
          )}
          <ReactionButton t={t} />
          {!phone && (
            <Round label={state.handRaised ? t.lower : t.hand} on={state.handRaised} onClick={() => void meet.raiseHand()}>
              <Hand className="size-5" />
            </Round>
          )}
          <Menu
            label={t.more}
            trigger={(props) => (
              <Round label={t.more} {...props}>
                <MoreVertical className="size-5" />
              </Round>
            )}
            items={[
              { label: state.handRaised ? t.lower : t.hand, icon: <Hand />, hidden: !phone, onSelect: () => void meet.raiseHand() },
              { label: state.screenOn ? t.sharingNow : t.present, icon: <MonitorUp />, hidden: !phone || (!canShare && !state.screenOn), onSelect: presentation },
              { label: t.layout, icon: <LayoutGrid />, onSelect: () => setViewOpen(true) },
              { label: `${t.blur}${state.blur ? ' ✓' : ''}`, icon: <Sparkles />, onSelect: () => void meet.toggleBlur() },
              { label: t.activities, icon: <Shapes />, onSelect: () => meet.setPanel('activities') },
              { label: t.controls, icon: <ShieldCheck />, hidden: !host, onSelect: () => meet.setPanel('controls') },
              { label: t.info, icon: <Info />, onSelect: () => meet.setPanel('info') },
              { label: locale === 'bn' ? 'ভাসমান ভিডিও' : 'Picture-in-picture', icon: <PictureInPicture2 />,
                hidden: typeof document === 'undefined' || !document.pictureInPictureEnabled,
                onSelect: () => {
                  const video = Array.from(stage.current?.querySelectorAll('video') ?? []).find(element => element.srcObject && !element.classList.contains('invisible') && element.readyState > 0);
                  if (video) void video.requestPictureInPicture().catch(() => meet.notice(locale === 'bn' ? 'ভিডিওকে ছোট করা যায়নি' : 'Picture-in-picture is unavailable'));
                  else meet.notice(locale === 'bn' ? 'এখন কোনো ভিডিও চলছে না' : 'No video is playing yet');
                } },
              { label: t.endAll, icon: <PhoneOff />, danger: true, hidden: !host, onSelect: () => setLeaveStep('confirm') },
            ]}
          />
          <button onClick={() => { if (host) setLeaveStep('choose'); else void meet.leave(); }} aria-label={t.leave} title={t.leave} className="inline-flex h-11 w-14 shrink-0 items-center justify-center rounded-full bg-red-500 transition hover:bg-red-600 sm:h-12 sm:w-16">
            <PhoneOff className="size-5" />
          </button>
        </div>
        {!phone && (
          <div className="flex flex-1 items-center justify-end gap-1">
            <PanelButton label={t.info} panel="info">
              <Info className="size-5" />
            </PanelButton>
            <PanelButton label={t.people} panel="people" badge={host ? waiting : 0} count={count}>
              <Users className="size-5" />
            </PanelButton>
            <PanelButton label={t.chat} panel="chat" badge={state.unreadChat}>
              <MessageSquare className="size-5" />
            </PanelButton>
            <PanelButton label={t.activities} panel="activities">
              <Shapes className="size-5" />
            </PanelButton>
            {host && (
              <PanelButton label={t.controls} panel="controls">
                <ShieldCheck className="size-5" />
              </PanelButton>
            )}
          </div>
        )}
      </footer>

      {/* Someone is asking to join: the host can let them in right here, as in Google Meet. */}
      <AnimatePresence>
        {host && knocking.length > 0 && panel !== 'people' && (
          <motion.div
            role="alert"
            initial={{ opacity: 0, y: -10 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -10 }}
            className="fixed top-16 left-1/2 z-[60] flex w-[min(28rem,calc(100vw-1rem))] -translate-x-1/2 items-center gap-3 rounded-2xl bg-white p-3 text-[#0b0c14] shadow-2xl"
          >
            <Avatar name={nameOf(chat, knocking[0]!.userId)} src={chat.profiles[knocking[0]!.userId]?.avatarUrl} size={40} />
            <p className="min-w-0 flex-1 text-sm font-bold">
              {knocking.length === 1 ? t.wantsJoin.replace('{name}', nameOf(chat, knocking[0]!.userId)) : t.manyWantJoin.replace('{n}', String(knocking.length))}
            </p>
            <button onClick={() => meet.setPanel('people')} className="shrink-0 rounded-full px-3 py-2 text-sm font-bold text-[#3730a3] hover:bg-[#eef0ff]">
              {t.view}
            </button>
            {knocking.length === 1 && (
              <button onClick={() => void meet.hostAction(knocking[0]!.id, 'admit')} className="shrink-0 rounded-full bg-[#3730a3] px-4 py-2 text-sm font-bold text-white hover:bg-[#312e81]">
                {t.admit}
              </button>
            )}
          </motion.div>
        )}
      </AnimatePresence>

      <ViewDialog t={t} open={viewOpen} onClose={() => setViewOpen(false)} />

      <Dialog open={shareOptions && state.screenOn} onClose={() => setShareOptions(false)} title={t.sharingNow}>
        <div className="grid gap-2 px-5 pb-5">
          {canShare && <Button variant="secondary" block onClick={() => { setShareOptions(false); void meet.changeScreenShare(true, true); }}>{t.presentElse}</Button>}
          <Button variant="danger" block onClick={() => { setShareOptions(false); void meet.changeScreenShare(false); }}>{t.stopSharing}</Button>
          <Button variant="ghost" block onClick={() => setShareOptions(false)}>{t.cancel}</Button>
        </div>
      </Dialog>

      <Dialog open={leaveStep !== null} onClose={() => setLeaveStep(null)} title={leaveStep === 'confirm' ? t.endAsk : t.leaveTitle} className="text-text">
        <div className="grid gap-2 px-5 pb-5">
          {leaveStep === 'choose' && <p className="mb-2 text-sm text-muted">{t.leaveNote}</p>}
          {leaveStep === 'choose' ? (
            <Button variant="secondary" block leading={<LogOut className="size-4" />} onClick={() => { setLeaveStep(null); void meet.leave(); }}>{t.leaveOnly}</Button>
          ) : (
            <Button variant="secondary" block onClick={() => setLeaveStep('choose')}>{t.back}</Button>
          )}
          <Button variant="secondary" block className="bg-danger-soft! text-[#a51f38]! hover:brightness-95 dark:text-danger! dark:hover:brightness-125" leading={<PhoneOff className="size-4" />} onClick={() => {
            if (leaveStep === 'confirm') {
              setLeaveStep(null);
              void meet.endForAll();
            } else setLeaveStep('confirm');
          }}>{t.endYes}</Button>
        </div>
      </Dialog>

      <AnimatePresence>
        {state.notice && (
          <motion.div role="status" initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} className="fixed bottom-24 left-1/2 z-50 -translate-x-1/2 rounded-2xl bg-white px-4 py-2.5 text-sm font-semibold text-[#0b0c14] shadow-2xl">
            {state.notice}
          </motion.div>
        )}
      </AnimatePresence>
      {/* Chat avatars need names for everyone in the room */}
      <span className="hidden">{Object.keys(chat.profiles).length}</span>
    </div>
  );
}

/** Shows the shared screen full screen and, on phones, turns it sideways. */
async function fullScreen(element: HTMLElement): Promise<boolean> {
  try {
    if (document.fullscreenElement) {
      await document.exitFullscreen();
      return true;
    }
    await element.requestFullscreen();
    await (screen.orientation as ScreenOrientation & { lock?: (o: string) => Promise<void> }).lock?.('landscape').catch(() => {});
    return true;
  } catch {
    return false;
  }
}

/** Phones (under 640px wide) keep the call bar to five buttons; the rest moves into More and the top bar. */
function usePhone() {
  const [phone, setPhone] = useState(false);
  useEffect(() => {
    const query = window.matchMedia('(max-width: 639px)');
    const update = () => setPhone(query.matches);
    update();
    query.addEventListener('change', update);
    return () => query.removeEventListener('change', update);
  }, []);
  return phone;
}

const LAYOUTS: Layout[] = ['auto', 'tiled', 'spotlight', 'sidebar'];

/** A small drawing of each layout, like the pictures in Google Meet's "Adjust view". */
function LayoutPicture({ layout }: { layout: Layout }) {
  const cell = 'rounded-[3px] bg-current';
  return (
    <span className="grid aspect-video w-full gap-[3px] rounded-lg bg-surface-2 p-1.5 text-subtle" aria-hidden>
      {layout === 'tiled' && (
        <span className="grid grid-cols-3 grid-rows-2 gap-[3px]">
          {Array.from({ length: 6 }, (_, i) => <span key={i} className={cell} />)}
        </span>
      )}
      {layout === 'spotlight' && <span className={cell} />}
      {layout === 'sidebar' && (
        <span className="grid grid-cols-[3fr_1fr] gap-[3px]">
          <span className={cell} />
          <span className="grid grid-rows-3 gap-[3px]">
            {Array.from({ length: 3 }, (_, i) => <span key={i} className={cell} />)}
          </span>
        </span>
      )}
      {layout === 'auto' && (
        <span className="grid grid-cols-[2fr_1fr] gap-[3px]">
          <span className={cell} />
          <span className="grid grid-rows-2 gap-[3px]">
            <span className={cell} />
            <span className={clsx(cell, 'opacity-50')} />
          </span>
        </span>
      )}
    </span>
  );
}

function ViewDialog({ t, open, onClose }: { t: T; open: boolean; onClose: () => void }) {
  const { layout, tiles, hideNoVideo } = useMeet();
  const notes: Record<Layout, string> = { auto: t.autoNote, tiled: t.tiledNote, spotlight: t.spotlightNote, sidebar: t.sidebarNote };
  return (
    <Dialog open={open} onClose={onClose} title={t.adjustView}>
      <div className="space-y-5 px-5 pb-6">
        <div role="radiogroup" aria-label={t.layout} className="grid grid-cols-2 gap-2.5">
          {LAYOUTS.map((option) => (
            <button
              key={option}
              type="button"
              role="radio"
              aria-checked={layout === option}
              onClick={() => meet.setLayout(option)}
              className={clsx(
                'flex flex-col gap-2 rounded-2xl border-2 p-2.5 text-left transition-colors',
                layout === option ? 'border-brand bg-brand-soft/40' : 'border-border hover:bg-surface-2',
              )}
            >
              <LayoutPicture layout={option} />
              <span className="flex items-center justify-between gap-2">
                <span className="text-sm font-bold">{t[option]}</span>
                {layout === option && <Check className="size-4 shrink-0 text-brand" aria-hidden />}
              </span>
              <span className="text-xs leading-snug font-medium text-subtle">{notes[option]}</span>
            </button>
          ))}
        </div>
        <label className="block">
          <span className="flex items-baseline justify-between">
            <span className="font-bold">{t.tilesLabel}</span>
            <span className="text-sm font-bold text-brand tabular-nums">{tiles}</span>
          </span>
          <span className="mb-2 block text-xs font-medium text-subtle">{t.tilesNote}</span>
          <input type="range" min={2} max={49} value={tiles} onChange={(event) => meet.setTiles(Number(event.target.value))} className="w-full accent-[var(--brand)]" />
        </label>
        <div className="flex items-center justify-between gap-3 rounded-2xl bg-surface-2 p-3">
          <span className="text-sm font-semibold">{t.hideNoVideo}</span>
          <Switch checked={hideNoVideo} onChange={meet.setHideNoVideo} label={t.hideNoVideo} />
        </div>
        <Button block onClick={onClose}>{t.done}</Button>
      </div>
    </Dialog>
  );
}

function Round({ label, onClick, off, on, className, children, ...rest }: { label: string; onClick: () => void; off?: boolean; on?: boolean; className?: string; children: React.ReactNode }) {
  return (
    <button
      onClick={onClick}
      aria-label={label}
      title={label}
      aria-pressed={off || on}
      className={clsx('inline-flex size-11 items-center justify-center rounded-full transition sm:size-12', off ? 'bg-red-500 hover:bg-red-600' : on ? 'bg-sky-500 text-white' : 'bg-white/12 hover:bg-white/20', className)}
      {...rest}
    >
      {children}
    </button>
  );
}

function PanelButton({ label, panel, badge = 0, count, className, children }: { label: string; panel: meet.Panel; badge?: number; count?: number; className?: string; children: React.ReactNode }) {
  const active = useMeet((s) => s.panel === panel);
  return (
    <button onClick={() => meet.setPanel(panel)} aria-label={label} title={label} aria-pressed={active} className={clsx('relative inline-flex h-11 min-w-11 items-center justify-center gap-1 rounded-full px-2 transition', active ? 'bg-sky-500/25 text-sky-300' : 'hover:bg-white/10', className)}>
      {children}
      {count !== undefined && <span className="hidden text-sm font-semibold sm:inline">{count}</span>}
      {badge > 0 && <span className="absolute -top-0.5 -right-0.5 inline-flex h-5 min-w-5 items-center justify-center rounded-full bg-sky-400 px-1 text-[0.7rem] font-bold text-[#0b0c14]">{badge}</span>}
    </button>
  );
}

function ReactionButton({ t }: { t: T }) {
  const [open, setOpen] = useState(false);
  return (
    <div className="relative">
      <Round label={t.react} on={open} onClick={() => setOpen(!open)}>
        <SmilePlus className="size-5" />
      </Round>
      <AnimatePresence>
        {open && (
          <motion.div initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 8 }} className="fixed bottom-20 left-1/2 z-30 flex max-w-[calc(100vw-1rem)] -translate-x-1/2 gap-0.5 overflow-x-auto rounded-full bg-[#1f2133] p-1.5 shadow-2xl sm:absolute sm:bottom-full sm:mb-3 sm:gap-1">
            {REACTIONS.map((emoji) => (
              <button key={emoji} onClick={() => meet.sendReaction(emoji)} className="inline-flex size-10 items-center justify-center rounded-full text-2xl transition-transform hover:scale-125 hover:bg-white/10" aria-label={emoji}>
                {emoji}
              </button>
            ))}
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

function Reactions() {
  const reactions = useMeet((s) => s.reactions);
  return (
    <div className="pointer-events-none absolute bottom-4 left-4 z-30 h-2/3 w-40" aria-hidden>
      <AnimatePresence>
        {reactions.map((reaction, index) => (
          <motion.div
            key={reaction.id}
            initial={{ opacity: 0, y: 0, x: (index % 4) * 18 }}
            animate={{ opacity: [0, 1, 1, 0], y: -320 }}
            transition={{ duration: 4, ease: 'easeOut' }}
            className="absolute bottom-0 flex flex-col items-center"
          >
            <span className="text-4xl">{reaction.emoji}</span>
            <span className="mt-1 max-w-28 truncate rounded-full bg-black/50 px-2 py-0.5 text-[0.65rem] font-semibold">{reaction.name}</span>
          </motion.div>
        ))}
      </AnimatePresence>
    </div>
  );
}

// ───────── Stage ─────────

function ShareTile({ presenter, name, t, pinned, togglePin, className }: {
  presenter: Participant; name: string; t: T; pinned: boolean; togglePin: () => void; className?: string;
}) {
  const tile = useRef<HTMLDivElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const [expanded, setExpanded] = useState(false);
  const [fallback, setFallback] = useState(false);
  useEffect(() => {
    const sync = () => setExpanded(document.fullscreenElement === tile.current);
    document.addEventListener('fullscreenchange', sync);
    return () => document.removeEventListener('fullscreenchange', sync);
  }, []);
  const open = async () => {
    if (!tile.current || await fullScreen(tile.current)) return;
    dialog.current?.showModal();
    setFallback(true);
  };
  const label = `${name} · ${t.presenting}`;
  return (
    <div ref={tile} className={clsx('relative touch-manipulation overflow-hidden rounded-2xl bg-black fullscreen:rounded-none', className)} onDoubleClick={open}>
      <VideoTile participant={presenter} name={label} source={Track.Source.ScreenShare} fit="contain" className="size-full" />
      <div className="absolute top-2 right-2 flex gap-1 rounded-full bg-black/60 p-0.5" onDoubleClick={(event) => event.stopPropagation()}>
        {!expanded && <button type="button" aria-pressed={pinned} title={pinned ? t.unpin : t.pin} aria-label={pinned ? t.unpin : t.pin}
          onClick={togglePin} className="grid size-9 place-items-center rounded-full text-white hover:bg-white/20">
          <Pin className={clsx('size-4', pinned && 'fill-white')} aria-hidden />
        </button>}
        <button type="button" title={expanded ? t.exitFullScreen : t.fullScreen} aria-label={expanded ? t.exitFullScreen : t.fullScreen} onClick={open}
          className="grid size-9 place-items-center rounded-full text-white hover:bg-white/20">
          {expanded ? <Minimize2 className="size-4" aria-hidden /> : <Maximize2 className="size-4" aria-hidden />}
        </button>
      </div>
      <dialog ref={dialog} aria-label={label} onClose={() => setFallback(false)} className="fixed inset-0 m-0 h-dvh max-h-none w-screen max-w-none bg-black text-white" onDoubleClick={(event) => {
        event.stopPropagation();
        event.currentTarget.close();
      }}>
        {fallback && <VideoTile participant={presenter} name={label} source={Track.Source.ScreenShare} fit="contain" className="size-full" />}
        <button type="button" aria-label={t.exitFullScreen} onClick={(event) => event.currentTarget.closest('dialog')?.close()}
          className="absolute top-3 right-3 grid size-11 place-items-center rounded-full bg-black/70"><Minimize2 className="size-5" aria-hidden /></button>
      </dialog>
    </div>
  );
}

function Stage({ t, hands }: { t: T; hands: Set<string> }) {
  const { locale } = useI18n();
  const phone = usePhone();
  const { room, layout, pinned, meeting, participants, tiles, hideNoVideo } = useMeet();
  const chat = useChat();
  const [pinnedShare, setPinnedShare] = useState<string | null>(null);
  useMeet((s) => s.version);
  if (!room) return null;
  const everyone: Participant[] = [room.localParticipant, ...room.remoteParticipants.values()];
  const name = (p: Participant) => (p.isLocal ? t.you : p.name || nameOf(chat, p.identity));
  const avatar = (p: Participant) => chat.profiles[p.identity]?.avatarUrl;
  const shares = everyone.filter((p) => {
    const publication = p.getTrackPublication(Track.Source.ScreenShare);
    return !!publication && !publication.isMuted;
  });
  const presenter = shares.find((p) => p.identity === pinnedShare) ?? shares[0];
  const shareTile = (p: Participant, className: string) => (
    <ShareTile key={p.identity} presenter={p} name={name(p)} t={t} pinned={p.identity === pinnedShare}
      togglePin={() => setPinnedShare((id) => id === p.identity ? null : p.identity)} className={className} />
  );
  const otherShares = shares.filter((p) => p !== presenter);
  // "Hide tiles without video" keeps your own tile and anyone pinned.
  const shown = (people: Participant[]) => (hideNoVideo ? people.filter((p) => p.isLocal || p.isCameraEnabled || p.identity === pinned) : people);
  const speaker = [...room.activeSpeakers].find((p) => !p.isLocal) ?? everyone[1] ?? everyone[0]!;
  const focus = (pinned && everyone.find((p) => p.identity === pinned)) || (layout === 'spotlight' || layout === 'sidebar' || (layout === 'auto' && everyone.length === 2) ? speaker : null);
  const isHost = meeting?.myRole !== 'participant';
  const isOwner = meeting?.myRole === 'host';
  // Google Meet's options for one person: pin for me; hosts can also mute, stop video, lower a hand,
  // make co-host and remove.
  const menuFor = (p: Participant) => {
    const record = participants.find((x) => x.userId === p.identity && x.admission === 'admitted');
    const manage = isHost && !p.isLocal && !!record && record.role !== 'host';
    return [
      { label: pinned === p.identity ? t.unpin : t.pin, icon: <Pin />, onSelect: () => meet.setPinned(p.identity) },
      { label: t.mute, icon: <MicOff />, hidden: !manage || !p.isMicrophoneEnabled, onSelect: () => void meet.hostAction(record!.id, 'mute') },
      { label: t.stopVideo, icon: <VideoOff />, hidden: !manage || !p.isCameraEnabled, onSelect: () => void meet.hostAction(record!.id, 'stop-video') },
      { label: t.lowerHand, icon: <Hand />, hidden: !manage || !record?.handRaisedAt, onSelect: () => void meet.hostAction(record!.id, 'lower-hand') },
      { label: record?.role === 'cohost' ? t.removeCohost : t.makeCohost, icon: <ShieldCheck />, hidden: !manage || !isOwner, onSelect: () => void meet.setCohost(p.identity, record?.role !== 'cohost') },
      { label: t.remove, icon: <LogOut />, danger: true, hidden: !manage, onSelect: () => void meet.hostAction(record!.id, 'remove') },
    ];
  };
  const tile = (p: Participant, extra?: string, compact?: boolean) => (
    <VideoTile key={p.identity} participant={p} name={name(p)} avatarName={p.name || nameOf(chat, p.identity)} avatarUrl={avatar(p)} mirror={p.isLocal} hand={hands.has(p.identity)} pinned={pinned === p.identity} menu={menuFor(p)} menuLabel={t.more}
      fit="contain" className={extra} compact={compact} meetingSurface onDoubleTap={(element) => void fullScreen(element)} />
  );

  if (everyone.length === 1 && !presenter)
    return (
      <div className="relative flex min-h-0 flex-1 items-center justify-center p-2 sm:p-4">
        {tile(everyone[0]!, 'size-full max-w-5xl')}
      </div>
    );

  // Phone held upright while someone presents: the shared screen at its own shape on top
  // (tap for full screen, which turns it sideways), everyone's cameras filling the space below.
  if (presenter && phone) {
    return (
      <div className="flex min-h-0 flex-1 flex-col gap-2 p-2">
        {shareTile(presenter, 'aspect-video max-h-[55%] w-full shrink-0')}
        {otherShares.length > 0 && (
          <div className="flex shrink-0 gap-2 overflow-x-auto pb-1">
            {otherShares.map((p) => shareTile(p, 'aspect-video w-36 shrink-0'))}
          </div>
        )}
        <Gallery fitCameras people={shown(everyone).slice(0, tiles)} render={(p, compact) => tile(p, 'shrink-0', compact)} />
      </div>
    );
  }

  // A pinned person takes the stage in every layout, as in Meet (in Tiled the others move beside them).
  if (presenter || (focus && (layout !== 'tiled' || pinned))) {
    const main = presenter ? (
      shareTile(presenter, 'min-h-0 min-w-0 flex-1')
    ) : (
      tile(focus!, 'min-h-0 flex-1')
    );
    const rest = everyone.filter((p) => presenter || p !== focus);
    const self = room.localParticipant;
    // On a phone the sidebar turns into a strip under the speaker; my own picture stays in its corner.
    const strip = phone && layout !== 'spotlight' && layout !== 'auto' ? shown(rest).filter((p) => p !== self).slice(0, tiles) : [];
    return (
      <div className={clsx('relative flex min-h-0 flex-1 gap-2 p-2 sm:gap-3 sm:p-3', strip.length > 0 && 'flex-col')}>
        {main}
        {strip.length > 0 && (
          <div className="scrollbar-thin flex h-28 shrink-0 gap-2 overflow-x-auto">
            {strip.map((p) => tile(p, 'aspect-[3/4] h-full shrink-0', true))}
          </div>
        )}
        {/* Phones have no side strip: keep my own picture in a corner, as Meet and WhatsApp do. */}
        {focus !== self && (
          <div className={clsx('absolute right-4 z-10 aspect-[3/4] w-24 overflow-hidden rounded-2xl shadow-2xl ring-1 ring-white/15 md:hidden', strip.length > 0 ? 'bottom-36' : 'bottom-4')}>
            {tile(self, 'size-full', true)}
          </div>
        )}
        {(otherShares.length > 0 || layout !== 'spotlight') && (
          <div className="scrollbar-thin hidden w-44 shrink-0 flex-col gap-3 overflow-y-auto sm:flex lg:w-64">
            {otherShares.map((p) => shareTile(p, 'aspect-video shrink-0'))}
            {layout !== 'spotlight' && shown(rest).slice(0, Math.min(tiles, 12)).map((p) => tile(p, 'aspect-video shrink-0', true))}
          </div>
        )}
      </div>
    );
  }

  const visible = shown(everyone);
  const overflow = visible.length - tiles;
  return <>
    <Gallery fitCameras people={visible.slice(0, tiles)} render={(p, compact) => tile(p, 'shrink-0', compact)} />
    {overflow > 0 && <button type="button" onClick={() => meet.setPanel('people')} className="mx-auto mb-1 flex shrink-0 items-center gap-2 rounded-full bg-white/10 px-3 py-2 text-sm font-semibold hover:bg-white/20">
      <Users className="size-4" aria-hidden />{t.morePeople.replace('{n}', overflow.toLocaleString(locale === 'bn' ? 'bn-BD' : 'en'))}
    </button>}
  </>;
}


// ───────── Side panels ─────────

function SidePanel({ t }: { t: T }) {
  const panel = useMeet((s) => s.panel)!;
  const titles = { people: t.people, chat: t.chat, activities: t.activities, controls: t.controls, info: t.info };
  return (
    <motion.aside
      initial={{ x: 30, opacity: 0 }}
      animate={{ x: 0, opacity: 1 }}
      exit={{ x: 30, opacity: 0 }}
      className="absolute inset-y-0 right-0 z-40 m-0 flex w-full flex-col bg-surface text-text sm:relative sm:m-3 sm:mb-0 sm:w-[360px] sm:rounded-3xl"
      aria-label={titles[panel]}
    >
      <div className="flex items-center justify-between px-5 pt-4 pb-2">
        <h2 className="text-lg font-bold">{titles[panel]}</h2>
        <button onClick={() => meet.setPanel(null)} aria-label="Close" className="inline-flex size-9 items-center justify-center rounded-full hover:bg-surface-2">
          <X className="size-5" />
        </button>
      </div>
      <div className="scrollbar-thin min-h-0 flex-1 overflow-y-auto px-5 pb-5">
        {panel === 'people' && <PeoplePanel t={t} />}
        {panel === 'chat' && <ChatPanel t={t} />}
        {panel === 'activities' && <ActivitiesPanel t={t} />}
        {panel === 'controls' && <ControlsPanel t={t} />}
        {panel === 'info' && <InfoPanel t={t} />}
      </div>
    </motion.aside>
  );
}

function PeoplePanel({ t }: { t: T }) {
  const { participants, meeting } = useMeet();
  const chat = useChat();
  const host = meeting?.myRole !== 'participant';
  const waiting = participants.filter((p) => p.admission === 'waiting');
  const present = participants.filter((p) => p.admission === 'admitted');
  const me = chat.me?.userId;
  const [person, setPerson] = useState<(typeof participants)[number] | null>(null);
  return (
    <div className="space-y-5">
      {host && waiting.length > 0 && (
        <section>
          <div className="mb-2 flex items-center justify-between">
            <h3 className="text-sm font-bold text-muted">
              {t.waiting} · {waiting.length}
            </h3>
            <button onClick={() => void meet.admitAll()} className="text-sm font-semibold text-brand">
              {t.admitAll}
            </button>
          </div>
          {waiting.map((p) => (
            <div key={p.id} className="flex items-center gap-3 py-2">
              <Avatar name={nameOf(chat, p.userId)} src={chat.profiles[p.userId]?.avatarUrl} size={36} />
              <span className="min-w-0 flex-1 truncate font-medium">{nameOf(chat, p.userId)}</span>
              <button onClick={() => void meet.hostAction(p.id, 'deny')} aria-label={t.deny} className="inline-flex size-9 items-center justify-center rounded-full text-danger hover:bg-danger-soft">
                <UserX className="size-4" />
              </button>
              <button onClick={() => void meet.hostAction(p.id, 'admit')} aria-label={t.admit} className="inline-flex size-9 items-center justify-center rounded-full bg-brand-soft text-brand">
                <UserCheck className="size-4" />
              </button>
            </div>
          ))}
        </section>
      )}
      <section>
        <div className="mb-2 flex items-center justify-between">
          <h3 className="text-sm font-bold text-muted">
            {t.inMeeting} · {present.length}
          </h3>
          {host && (
            <button onClick={() => void meet.muteAll()} className="text-sm font-semibold text-brand">
              {t.muteAll}
            </button>
          )}
        </div>
        {present.map((p) => (
          <div key={p.id} className="flex items-center gap-3 py-2">
            <Avatar name={nameOf(chat, p.userId)} src={chat.profiles[p.userId]?.avatarUrl} size={36} />
            <span className="min-w-0 flex-1">
              <span className="block truncate font-medium">{p.userId === me ? t.you : nameOf(chat, p.userId)}</span>
              {p.role !== 'participant' && <span className="text-xs text-subtle">{p.role === 'host' ? t.host : t.cohost}</span>}
            </span>
            {p.handRaisedAt && <Hand className="size-4 text-amber-500" aria-label={t.hand} />}
            <button type="button" onClick={() => setPerson(p)} aria-label={t.more} title={t.more} className="inline-flex size-9 items-center justify-center rounded-full text-muted transition-colors hover:bg-surface-2 hover:text-text">
              <MoreVertical className="size-4" />
            </button>
          </div>
        ))}
      </section>
      <PersonCard t={t} person={person} onClose={() => setPerson(null)} />
    </div>
  );
}

/**
 * One person's options as a card: who they are (photo, name, role, mic, camera, hand) and what
 * you can do, with big tappable tiles. Everyone can pin; hosts also manage.
 */
function PersonCard({ t, person, onClose }: { t: T; person: MeetingParticipantInfo | null; onClose: () => void }) {
  const { meeting, pinned, room } = useMeet();
  const chat = useChat();
  const me = chat.me?.userId;
  if (!person) return <Dialog open={false} onClose={onClose} title=""><span /></Dialog>;
  const live = room ? (person.userId === me ? room.localParticipant : room.remoteParticipants.get(person.userId)) : undefined;
  const micOn = !!live?.isMicrophoneEnabled;
  const camOn = !!live?.isCameraEnabled;
  const host = meeting?.myRole !== 'participant' && person.userId !== me && person.role !== 'host';
  const owner = meeting?.myRole === 'host';
  const name = person.userId === me ? t.you : nameOf(chat, person.userId);
  const run = (action: () => unknown) => () => {
    onClose();
    void action();
  };
  const tiles = [
    { label: pinned === person.userId ? t.unpin : t.pin, icon: <Pin />, tone: 'bg-sky-500/12 text-sky-600 dark:text-sky-300', show: true, onClick: run(() => meet.setPinned(person.userId)) },
    { label: t.mute, icon: <MicOff />, tone: 'bg-amber-500/14 text-amber-600 dark:text-amber-300', show: host && micOn, onClick: run(() => meet.hostAction(person.id, 'mute')) },
    { label: t.stopVideo, icon: <VideoOff />, tone: 'bg-violet-500/12 text-violet-600 dark:text-violet-300', show: host && camOn, onClick: run(() => meet.hostAction(person.id, 'stop-video')) },
    { label: t.lowerHand, icon: <Hand />, tone: 'bg-orange-500/12 text-orange-600 dark:text-orange-300', show: host && !!person.handRaisedAt, onClick: run(() => meet.hostAction(person.id, 'lower-hand')) },
    { label: person.role === 'cohost' ? t.removeCohost : t.makeCohost, icon: <ShieldCheck />, tone: 'bg-emerald-500/12 text-emerald-600 dark:text-emerald-300', show: host && owner, onClick: run(() => meet.setCohost(person.userId, person.role !== 'cohost')) },
  ].filter((tile) => tile.show);
  return (
    <Dialog open onClose={onClose} title={name}>
      <div className="space-y-4 px-5 pb-6">
        <div className="flex items-center gap-4 rounded-3xl bg-surface-2 p-4">
          <Avatar name={nameOf(chat, person.userId)} src={chat.profiles[person.userId]?.avatarUrl} size={60} />
          <div className="min-w-0 flex-1">
            <p className="truncate text-lg font-extrabold">{name}</p>
            <div className="mt-1.5 flex flex-wrap items-center gap-1.5 text-xs font-bold">
              {person.role !== 'participant' && <span className="rounded-full bg-brand-soft px-2.5 py-1 text-brand">{person.role === 'host' ? t.host : t.cohost}</span>}
              <span className={clsx('inline-flex items-center gap-1 rounded-full px-2.5 py-1', micOn ? 'bg-success/12 text-success' : 'bg-surface-3 text-muted')}>
                {micOn ? <Mic className="size-3.5" aria-hidden /> : <MicOff className="size-3.5" aria-hidden />}
                {t.mic}
              </span>
              <span className={clsx('inline-flex items-center gap-1 rounded-full px-2.5 py-1', camOn ? 'bg-success/12 text-success' : 'bg-surface-3 text-muted')}>
                {camOn ? <Video className="size-3.5" aria-hidden /> : <VideoOff className="size-3.5" aria-hidden />}
                {t.cam}
              </span>
              {person.handRaisedAt && <span className="rounded-full bg-amber-500/15 px-2.5 py-1 text-amber-600 dark:text-amber-300">✋</span>}
            </div>
          </div>
        </div>
        <div className="grid grid-cols-2 gap-2.5">
          {tiles.map((tile) => (
            <button key={tile.label} type="button" onClick={tile.onClick} className="flex min-h-24 flex-col items-start justify-between gap-3 rounded-2xl border border-border bg-surface p-3.5 text-left transition hover:-translate-y-0.5 hover:shadow-float">
              <span className={clsx('inline-flex size-10 items-center justify-center rounded-xl [&>svg]:size-5', tile.tone)}>{tile.icon}</span>
              <span className="text-sm leading-snug font-bold">{tile.label}</span>
            </button>
          ))}
        </div>
        {host && (
          <button type="button" onClick={run(() => meet.hostAction(person.id, 'remove'))} className="flex w-full items-center justify-center gap-2 rounded-2xl bg-danger-soft px-4 py-3.5 font-bold text-danger transition hover:brightness-95">
            <LogOut className="size-5" aria-hidden />
            {t.remove}
          </button>
        )}
      </div>
    </Dialog>
  );
}

function ChatPanel({ t }: { t: T }) {
  const { locale } = useI18n();
  const { chat: lines, meeting } = useMeet();
  const chat = useChat();
  const [text, setText] = useState('');
  const end = useRef<HTMLDivElement>(null);
  // A block body: newer browsers return a Promise from scrollIntoView, and React would call it as the cleanup.
  useEffect(() => {
    end.current?.scrollIntoView({ behavior: 'smooth' });
  }, [lines.length]);
  const off = meeting?.controls.hostManagement && !meeting.controls.allowChat && meeting.myRole === 'participant';
  return (
    <div className="flex h-full flex-col">
      <div className="flex-1 space-y-3">
        {lines.map((line) => (
          <div key={line.id}>
            <p className="text-xs">
              <span className="font-bold">{line.userId === chat.me?.userId ? t.you : nameOf(chat, line.userId)}</span>
              <span className="ml-2 text-subtle">{timeOf(line.createdAt, locale)}</span>
            </p>
            <p className="text-sm break-words whitespace-pre-wrap">{line.body}</p>
          </div>
        ))}
        <div ref={end} />
      </div>
      <form
        className="sticky bottom-0 mt-3 flex items-center gap-2 bg-surface pt-2"
        onSubmit={(event) => {
          event.preventDefault();
          if (!text.trim()) return;
          void meet.sendChat(text.trim());
          setText('');
        }}
      >
        <input value={text} disabled={!!off} onChange={(e) => setText(e.target.value)} placeholder={off ? t.chatOff : t.message} maxLength={2000} className="h-11 flex-1 rounded-full bg-surface-2 px-4 text-sm outline-none focus:ring-1 focus:ring-[var(--ring-field)] disabled:opacity-60" />
        <button type="submit" aria-label={t.send} disabled={!text.trim()} className="inline-flex size-11 items-center justify-center rounded-full text-brand disabled:opacity-40">
          <Send className="size-5" />
        </button>
      </form>
    </div>
  );
}

function ActivitiesPanel({ t }: { t: T }) {
  const [tab, setTab] = useState<'polls' | 'qa' | 'breakouts' | 'recording'>('polls');
  const host = useMeet((s) => s.meeting?.myRole !== 'participant');
  const tabs = [
    { id: 'polls' as const, label: t.polls, icon: BarChart3 },
    { id: 'qa' as const, label: t.qa, icon: Captions },
    ...(host ? [{ id: 'breakouts' as const, label: t.breakouts, icon: LayoutGrid }, { id: 'recording' as const, label: t.recording, icon: Radio }] : []),
  ];
  return (
    <div>
      <div className="mb-4 flex flex-wrap gap-1.5">
        {tabs.map((item) => (
          <button key={item.id} onClick={() => setTab(item.id)} className={clsx('flex items-center gap-1.5 rounded-full px-3 py-1.5 text-sm font-semibold', tab === item.id ? 'bg-brand-soft text-brand' : 'bg-surface-2 text-muted')}>
            <item.icon className="size-4" aria-hidden />
            {item.label}
          </button>
        ))}
      </div>
      {tab === 'polls' && <Polls t={t} />}
      {tab === 'qa' && <QA t={t} />}
      {tab === 'breakouts' && <Breakouts t={t} />}
      {tab === 'recording' && <Recording t={t} />}
    </div>
  );
}

function Polls({ t }: { t: T }) {
  const { polls, meeting } = useMeet();
  const host = meeting?.myRole !== 'participant';
  const [question, setQuestion] = useState('');
  const [options, setOptions] = useState('');
  const [multiple, setMultiple] = useState(false);
  return (
    <div className="space-y-4">
      {host && (
        <form
          className="space-y-2 rounded-2xl border border-border p-3"
          onSubmit={(event) => {
            event.preventDefault();
            const list = options.split('\n').map((o) => o.trim()).filter(Boolean);
            if (!question.trim() || list.length < 2) return;
            void meet.createPoll(question.trim(), list, multiple);
            setQuestion('');
            setOptions('');
          }}
        >
          <p className="text-sm font-bold">{t.newPoll}</p>
          <input value={question} onChange={(e) => setQuestion(e.target.value)} placeholder={t.question} className="h-10 w-full rounded-xl bg-surface-2 px-3 text-sm outline-none focus:ring-1 focus:ring-[var(--ring-field)]" />
          <textarea value={options} onChange={(e) => setOptions(e.target.value)} placeholder={t.options} rows={3} className="w-full resize-none rounded-xl bg-surface-2 px-3 py-2 text-sm outline-none focus:ring-1 focus:ring-[var(--ring-field)]" />
          <label className="flex items-center justify-between text-sm">
            {t.multiple}
            <Switch checked={multiple} onChange={setMultiple} label={t.multiple} />
          </label>
          <Button size="sm" type="submit" block>
            {t.launch}
          </Button>
        </form>
      )}
      {polls.map((poll) => {
        const total = Math.max(1, poll.options.reduce((sum, o) => sum + (o.votes ?? 0), 0));
        return (
          <div key={poll.id} className="rounded-2xl border border-border p-3">
            <p className="font-bold">{poll.question}</p>
            <div className="mt-2 space-y-2">
              {poll.options.map((option) => {
                const chosen = poll.myVotes.includes(option.id);
                return (
                  <button
                    key={option.id}
                    disabled={poll.status !== 'open'}
                    onClick={() => void meet.votePoll(poll.id, poll.multipleChoice ? (chosen ? poll.myVotes.filter((v) => v !== option.id) : [...poll.myVotes, option.id]) : [option.id])}
                    className={clsx('relative block w-full overflow-hidden rounded-xl border px-3 py-2 text-left text-sm', chosen ? 'border-brand' : 'border-border')}
                  >
                    {option.votes !== null && <span className="absolute inset-y-0 left-0 bg-brand-soft" style={{ width: `${((option.votes ?? 0) / total) * 100}%` }} />}
                    <span className="relative flex items-center justify-between gap-2">
                      <span className="flex items-center gap-2">
                        {chosen && <Check className="size-4 text-brand" aria-hidden />}
                        {option.label}
                      </span>
                      {option.votes !== null && <span className="font-semibold">{option.votes}</span>}
                    </span>
                  </button>
                );
              })}
            </div>
            <div className="mt-2 flex items-center justify-between text-xs text-subtle">
              <span>{t.voters.replace('{n}', String(poll.totalVoters))}</span>
              {host && poll.status === 'open' && (
                <button onClick={() => void meet.closePoll(poll.id)} className="font-semibold text-brand">
                  {t.close}
                </button>
              )}
            </div>
          </div>
        );
      })}
    </div>
  );
}

function QA({ t }: { t: T }) {
  const { questions, meeting } = useMeet();
  const chat = useChat();
  const host = meeting?.myRole !== 'participant';
  const [body, setBody] = useState('');
  const [anonymous, setAnonymous] = useState(false);
  return (
    <div className="space-y-3">
      <form
        className="space-y-2"
        onSubmit={(event) => {
          event.preventDefault();
          if (!body.trim()) return;
          void meet.ask(body.trim(), anonymous);
          setBody('');
        }}
      >
        <textarea value={body} onChange={(e) => setBody(e.target.value)} placeholder={t.ask} maxLength={500} rows={2} className="w-full resize-none rounded-xl bg-surface-2 px-3 py-2 text-sm outline-none focus:ring-1 focus:ring-[var(--ring-field)]" />
        <div className="flex items-center justify-between">
          <label className="flex items-center gap-2 text-sm">
            <Switch checked={anonymous} onChange={setAnonymous} label={t.anonymous} />
            {t.anonymous}
          </label>
          <Button size="sm" type="submit" disabled={!body.trim()}>
            {t.send}
          </Button>
        </div>
      </form>
      {questions.map((q) => (
        <div key={q.id} className={clsx('rounded-2xl border border-border p-3', q.status === 'answered' && 'opacity-60')}>
          <p className="text-xs font-semibold text-subtle">{q.userId ? nameOf(chat, q.userId, t.you) : t.anonymous.replace(/^Ask /, '')}</p>
          <p className="mt-1 text-sm">{q.body}</p>
          <div className="mt-2 flex items-center gap-2">
            <button onClick={() => void meet.upvote(q.id, !q.votedByMe)} aria-pressed={q.votedByMe} className={clsx('flex items-center gap-1 rounded-full px-2.5 py-1 text-xs font-bold', q.votedByMe ? 'bg-brand text-[var(--surface)]' : 'bg-surface-2')}>
              <ThumbsUp className="size-3.5" aria-hidden />
              {q.votes}
            </button>
            {q.status === 'answered' && <span className="text-xs font-semibold text-success">{t.answered}</span>}
            {host && q.status !== 'answered' && (
              <button onClick={() => void meet.markQuestion(q.id, 'answered')} className="ml-auto text-xs font-semibold text-brand">
                {t.answered}
              </button>
            )}
            {host && (
              <button onClick={() => void meet.markQuestion(q.id, 'hidden')} className={clsx('text-xs font-semibold text-muted', q.status === 'answered' && 'ml-auto')}>
                {t.hide}
              </button>
            )}
          </div>
        </div>
      ))}
    </div>
  );
}

function Breakouts({ t }: { t: T }) {
  const { participants, breakouts } = useMeet();
  const chat = useChat();
  const [rooms, setRooms] = useState(2);
  const [minutes, setMinutes] = useState('');
  const [message, setMessage] = useState('');
  const people = participants.filter((p) => p.admission === 'admitted' && p.role === 'participant');
  const plan = useMemo(() => {
    const groups = Array.from({ length: rooms }, (_, index) => ({ name: `Room ${index + 1}`, participantIds: [] as string[] }));
    people.forEach((person, index) => groups[index % rooms]!.participantIds.push(person.id));
    return groups;
  }, [people, rooms]);
  if (breakouts.length)
    return (
      <div className="space-y-3">
        {breakouts.map((room) => (
          <div key={room.id} className="rounded-2xl border border-border p-3">
            <p className="font-bold">{room.name}</p>
            <p className="mt-1 text-sm text-muted">{room.userIds.map((id) => nameOf(chat, id)).join(', ') || '-'}</p>
          </div>
        ))}
        <form
          className="flex gap-2"
          onSubmit={(event) => {
            event.preventDefault();
            if (message.trim()) void meet.broadcastToBreakouts(message.trim());
            setMessage('');
          }}
        >
          <input value={message} onChange={(e) => setMessage(e.target.value)} placeholder={t.broadcast} className="h-10 flex-1 rounded-xl bg-surface-2 px-3 text-sm outline-none" />
          <Button size="sm" type="submit">
            {t.send}
          </Button>
        </form>
        <Button variant="danger" block onClick={() => void meet.closeBreakouts()}>
          {t.closeRooms}
        </Button>
      </div>
    );
  return (
    <div className="space-y-3">
      <label className="flex items-center justify-between text-sm font-semibold">
        {t.rooms}
        <input type="number" min={1} max={20} value={rooms} onChange={(e) => setRooms(Math.max(1, Math.min(20, Number(e.target.value) || 1)))} className="h-10 w-20 rounded-xl bg-surface-2 px-3 text-center" />
      </label>
      <label className="flex items-center justify-between text-sm font-semibold">
        {t.minutes}
        <input type="number" min={1} max={240} value={minutes} onChange={(e) => setMinutes(e.target.value)} className="h-10 w-20 rounded-xl bg-surface-2 px-3 text-center" />
      </label>
      {plan.map((room) => (
        <div key={room.name} className="rounded-2xl border border-border p-3 text-sm">
          <p className="font-bold">{room.name}</p>
          <p className="text-muted">{room.participantIds.map((id) => nameOf(chat, participants.find((p) => p.id === id)!.userId)).join(', ') || '-'}</p>
        </div>
      ))}
      <Button block disabled={!people.length} onClick={() => void meet.openBreakouts(plan, minutes ? Number(minutes) : null)}>
        {t.openRooms}
      </Button>
    </div>
  );
}

function Recording({ t }: { t: T }) {
  const meeting = useMeet((s) => s.meeting)!;
  const [rtmp, setRtmp] = useState('');
  const [error, setError] = useState<string | null>(null);
  const run = (job: Promise<unknown>) => job.then(() => setError(null)).catch((err: Error) => setError(err.message));
  const recording = meeting.recording?.kind === 'recording';
  const streaming = meeting.recording?.kind === 'stream';
  return (
    <div className="space-y-4">
      <div className="rounded-2xl border border-border p-3">
        <p className="font-bold">{t.recording}</p>
        <Button className="mt-2" size="sm" variant={recording ? 'danger' : 'primary'} onClick={() => void run(recording ? meet.stopRecording('recording') : meet.startRecording('recording'))}>
          {recording ? t.stopRecording : t.startRecording}
        </Button>
      </div>
      <div className="space-y-2 rounded-2xl border border-border p-3">
        <p className="font-bold">{t.streaming}</p>
        {!streaming && <input value={rtmp} onChange={(e) => setRtmp(e.target.value)} placeholder={t.rtmp} className="h-10 w-full rounded-xl bg-surface-2 px-3 text-sm outline-none" />}
        <Button size="sm" variant={streaming ? 'danger' : 'primary'} disabled={!streaming && !rtmp.trim()} onClick={() => void run(streaming ? meet.stopRecording('stream') : meet.startRecording('stream', rtmp.trim()))}>
          {streaming ? t.stopStream : t.startStream}
        </Button>
      </div>
      {error && <p role="alert" className="rounded-xl bg-danger-soft p-3 text-sm text-danger">{error}</p>}
    </div>
  );
}

function ControlsPanel({ t }: { t: T }) {
  const meeting = useMeet((s) => s.meeting)!;
  const c = meeting.controls;
  const row = (label: string, value: boolean, onChange: (value: boolean) => void, disabled = false) => (
    <div className={clsx('flex items-start justify-between gap-4 py-2.5', disabled && 'opacity-50')}>
      <span className="text-sm font-semibold">{label}</span>
      <Switch checked={value} onChange={(v) => !disabled && onChange(v)} label={label} />
    </div>
  );
  return (
    <div className="divide-y divide-border">
      {row(t.hostManagement, c.hostManagement, (v) => void meet.updateControls({ hostManagement: v }))}
      <div className="py-2">
        {row(t.allowShare, c.allowScreenShare, (v) => void meet.updateControls({ allowScreenShare: v }), !c.hostManagement)}
        {row(t.allowChat, c.allowChat, (v) => void meet.updateControls({ allowChat: v }), !c.hostManagement)}
        {row(t.allowReactions, c.allowReactions, (v) => void meet.updateControls({ allowReactions: v }), !c.hostManagement)}
        {row(t.allowUnmute, c.allowUnmute, (v) => void meet.updateControls({ allowUnmute: v }), !c.hostManagement)}
        {row(t.allowVideo, c.allowVideo, (v) => void meet.updateControls({ allowVideo: v }), !c.hostManagement)}
      </div>
      {row(t.lock, c.locked, (v) => void meet.updateControls({ locked: v }))}
      <div className="py-3">
        <AccessPicker value={meeting.access} onChange={(value) => void meet.updateAccess(value)} />
      </div>
    </div>
  );
}

function InfoPanel({ t }: { t: T }) {
  const meeting = useMeet((s) => s.meeting)!;
  const [copied, setCopied] = useState(false);
  const [sharing, setSharing] = useState(false);
  const link = `${location.origin}/meet/${meeting.code}`;
  return (
    <div className="space-y-4">
      <div>
        <p className="text-sm font-bold">{t.joinInfo}</p>
        <p className="mt-1 text-sm break-all text-muted">{link}</p>
      </div>
      <Button
        variant="secondary"
        leading={copied ? <Check className="size-4" /> : <Copy className="size-4" />}
        onClick={() => void navigator.clipboard.writeText(`${meeting.title ? `${meeting.title}\n` : ''}${link}`).then(() => setCopied(true))}
      >
        {copied ? t.copied : t.copy}
      </Button>
      <Button variant="secondary" leading={<MessageSquarePlus className="size-4" />} onClick={() => setSharing(true)}>
        {t.shareInChat}
      </Button>
      <ShareMeetingInChat meeting={sharing ? meeting : null} onClose={() => setSharing(false)} />
    </div>
  );
}

export { Dialog };
