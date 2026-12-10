'use client';

import { memo, useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { AlertCircle, Ban, ChevronDown, Clock, Copy, ExternalLink, Info, Link2, Lock, MessageCircle, Pencil, Pin, PinOff, Play, Reply, ReplyAll, SmilePlus, SquareCheck, Star, StarOff, Trash2 } from 'lucide-react';
import { DELETE_FOR_EVERYONE_WINDOW_MS, EDIT_WINDOW_MS, findMentions, readLinkPreview, readMentions, type AttachmentRef, type LinkPreview, type Mention, type PollBody } from '@talkie/contracts';
import { DocumentAttachment, ImageAttachment, MediaGallery, PhotoAlbum, PollView, VideoAttachment, VoiceAttachment } from './attachments';
import { attachmentAvailable, cachedAttachment, embeddedThumb, subscribeAttachmentCache } from '@/lib/chat/media';
import { CallLine } from './call-line';
import { ReactorsDialog } from './reactors';
import { useI18n } from '@/lib/i18n';
import { nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { chatStrings, timeOf } from '@/lib/chat/strings';
import { Ticks } from './conversation-list';
import { previewText, systemText } from './text';
import { canForward, canRetrySend, startDirect } from '@/lib/chat/engine';
import { useRouter } from 'next/navigation';
import { Avatar } from '@/components/ui/primitives';
import { groupMentionAliases } from '@/lib/chat/mentions';
import { MemberProfileDialog } from './member-profile';

export const QUICK_REACTIONS = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

export interface BubbleActions {
  reply: (message: ChatMessage) => void;
  edit: (message: ChatMessage) => void;
  remove: (message: ChatMessage) => void;
  react: (message: ChatMessage, emoji: string | null) => void;
  star: (message: ChatMessage) => void;
  pin: (message: ChatMessage, pinned: boolean) => void;
  info: (message: ChatMessage) => void;
  retry: (message: ChatMessage) => void;
  jumpTo: (messageId: string) => void;
  copy: (text: string) => void;
  forward: (message: ChatMessage) => void;
  select: (message: ChatMessage) => void;
}

/** Tappable links and group mentions rendered inline with the original message text. */
const linkify = (text: string, mentions: readonly Mention[], me: string | undefined, onProfile: (userId: string) => void) => {
  const spans: React.ReactNode[] = [];
  const plain = (part: string, offset: number) => part.split(/(https?:\/\/[^\s]+)/g).forEach((piece, index) => {
    spans.push(index % 2 ? (
      <a key={'link-' + offset + '-' + index} href={piece} target="_blank" rel="noopener noreferrer nofollow"
        className="break-all underline underline-offset-2 hover:opacity-80">{piece}</a>
    ) : piece);
  });
  let at = 0;
  for (const mention of mentions) {
    plain(text.slice(at, mention.start), at);
    const label = text.slice(mention.start, mention.end);
    spans.push(mention.userId === 'all'
      ? <strong key={mention.start} className="chat-mention chat-mention-highlight">{label}</strong>
      : <button type="button" key={mention.start} onClick={() => onProfile(mention.userId)} className={clsx(
        'chat-mention inline max-w-full text-left wrap-anywhere hover:underline focus-visible:underline',
        mention.userId === me && 'chat-mention-highlight',
      )}>{label}</button>);
    at = mention.end;
  }
  plain(text.slice(at), at);
  return spans;
};

const onlyEmoji = (text: string) => /^(\p{Extended_Pictographic}|\p{Emoji_Component}|\s){1,12}$/u.test(text) && [...text.replace(/\s/g, '')].length <= 6;

function LinkPreviewCard({ preview, mine }: { preview: LinkPreview; mine: boolean }) {
  const domain = new URL(preview.url).hostname.replace(/^www\./, '');
  const [broken, setBroken] = useState(false);
  return (
    <a href={preview.url} target="_blank" rel="noopener noreferrer nofollow"
      className={clsx('group/link my-1 flex w-96 max-w-full items-stretch overflow-hidden rounded-xl transition hover:brightness-110 focus-visible:outline-2 focus-visible:-outline-offset-2',
        mine ? 'bg-[color-mix(in_srgb,var(--bubble-out-text)_8%,transparent)]' : 'bg-surface-2')}>
      {preview.thumbnail && !broken && <span className="relative block w-[5.25rem] shrink-0 self-stretch sm:w-24">
        <img src={preview.thumbnail} onError={() => setBroken(true)} alt="" loading="lazy" decoding="async" className="absolute inset-0 h-full w-full object-cover" />
        {preview.video && <span className="absolute inset-0 grid place-items-center">
          <span className="grid size-8 place-items-center rounded-full bg-black/70 text-white"><Play className="ml-0.5 size-4 fill-current" aria-hidden /></span>
        </span>}
      </span>}
      <span className="flex min-w-0 flex-1 flex-col gap-1 px-3 py-2.5">
        <span className="line-clamp-2 break-words text-sm leading-tight font-semibold">{preview.title}</span>
        {preview.description && <span className={clsx('line-clamp-1 break-words text-xs', mine ? 'text-[var(--bubble-out-meta)]' : 'text-muted')}>{preview.description}</span>}
        <span className={clsx('flex min-w-0 items-center gap-1.5 text-xs', mine ? 'text-[var(--bubble-out-text)]' : 'text-text')}>
          <Link2 className="size-3.5 shrink-0" aria-hidden />
          <span className="truncate" dir="ltr">{domain}</span>
          <ExternalLink className="ml-auto size-3 shrink-0 opacity-70" aria-hidden />
        </span>
      </span>
    </a>
  );
}

export const MessageBubble = memo(function MessageBubble({
  message,
  conversationId,
  isGroup,
  firstOfRun,
  lastOfRun,
  pinned,
  canManagePins,
  canModerate,
  actions,
  highlighted,
}: {
  message: ChatMessage;
  conversationId: string;
  isGroup: boolean;
  firstOfRun: boolean;
  lastOfRun: boolean;
  pinned: boolean;
  canManagePins: boolean;
  canModerate: boolean;
  actions: BubbleActions;
  highlighted: boolean;
}) {
  const { locale } = useI18n();
  const s = chatStrings(locale);
  const state = useChat();
  const router = useRouter();
  const groupMembers = state.members[conversationId];
  const me = state.me?.userId;
  const mentionAliases = useMemo(() => isGroup && message.body?.text?.includes('@') && !Array.isArray(message.body.mentions)
    ? groupMentionAliases(state, conversationId) : new Map<string, string | null>(),
    [isGroup, message.body, conversationId, groupMembers, state.profiles]);
  const mine = message.senderId === me;
  const [menu, setMenu] = useState(false);
  const [picker, setPicker] = useState(false);
  const [reactors, setReactors] = useState(false);
  const [profileId, setProfileId] = useState<string | null>(null);
  const closeProfile = useCallback(() => setProfileId(null), []);
  const closeReactors = useCallback(() => setReactors(false), []);
  const [upward, setUpward] = useState(false);
  const [gallery, setGallery] = useState<AttachmentRef | null>(null);
  const box = useRef<HTMLDivElement>(null);
  const attachments = Array.isArray(message.body?.attachments) ? message.body.attachments as AttachmentRef[] : undefined;
  const hasForwardFiles = !!attachments?.length && canForward(message);
  const forwardReady = useSyncExternalStore(subscribeAttachmentCache,
    () => hasForwardFiles && attachments!.every(attachmentAvailable), () => false);
  const quickForward = forwardReady ? <button type="button" onClick={() => actions.forward(message)}
    aria-label={locale === 'bn' ? 'ফরওয়ার্ড' : 'Forward'}
    className={clsx('absolute top-1/2 z-20 grid size-9 -translate-y-1/2 place-items-center rounded-full bg-surface text-muted shadow-soft hover:text-text',
      mine ? 'right-full mr-1' : 'left-full ml-1')}>
    <ReplyAll className="size-5 -scale-x-100" aria-hidden />
  </button> : null;

  useEffect(() => {
    if (!menu && !picker) return;
    const close = (event: MouseEvent) => {
      if (!box.current?.contains(event.target as Node)) {
        setMenu(false);
        setPicker(false);
      }
    };
    const onKey = (event: KeyboardEvent) => event.key === 'Escape' && (setMenu(false), setPicker(false));
    document.addEventListener('mousedown', close);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', close);
      document.removeEventListener('keydown', onKey);
    };
  }, [menu, picker]);

  if (!message.deletedAt && message.systemEvent?.type === 'call' && message.systemEvent.call) return <CallLine message={message} isGroup={isGroup} />;

  if (message.kind === 'system' && message.systemEvent) {
    return (
      <div className="my-2 flex justify-center px-4">
        <span className="max-w-[85%] rounded-xl bg-surface/90 px-3 py-1.5 text-center text-xs font-medium text-muted shadow-soft">{systemText(state, message.systemEvent, s)}</span>
      </div>
    );
  }

  const deleted = !!message.deletedAt;
  const openMedia = (item: AttachmentRef) => {
    if (!item.mediaId.startsWith('local-') || cachedAttachment(item)) setGallery(item);
  };
  const text = message.body?.text ?? '';
  const mentions = isGroup ? readMentions(text, message.body?.mentions) ?? findMentions(text, mentionAliases) : [];
  const linkPreview = !deleted && message.kind === 'text' ? readLinkPreview(message.body?.linkPreview, text) : undefined;
  const poll = message.body?.poll as PollBody | undefined;
  const pollWithMeta = !deleted && !!poll && !text;
  const uploading = state.uploads[message.id] ?? null;
  const emojiOnly = !deleted && !!text && !attachments && onlyEmoji(text);
  // Photos and videos: with no caption the time sits on the picture, and with nothing else around them
  // (no reply, no forward) they stand in the chat without a bubble, as in WhatsApp; in groups the sender's name sits above.
  const media = !deleted && (message.kind === 'image' || message.kind === 'video') && !!attachments?.length;
  const photo = media && !text;
  const voiceWithMeta = !deleted && message.kind === 'voice' && attachments?.length === 1 && !text;
  const bare = photo && !message.replyToId && !message.forwardedCount && !poll;
  const named = isGroup && !mine && firstOfRun;
  const mediaTail = bare && firstOfRun && !named;
  const gold = mine;
  const age = Date.now() - new Date(message.createdAt).getTime();
  const local = message.id.startsWith('local:');
  const canEdit = mine && !deleted && !local && message.kind === 'text' && age < EDIT_WINDOW_MS;
  const canEditPoll = mine && !deleted && !local && !!poll && !message.pollVotes?.some((vote) => vote.userIds.length > 0);
  const canDeleteEveryone = !deleted && !local && ((mine && age < DELETE_FOR_EVERYONE_WINDOW_MS) || (isGroup && canModerate));
  const myReaction = message.reactions.find((r) => me && r.userIds.includes(me))?.emoji ?? null;
  const reactionTotal = message.reactions.reduce((sum, r) => sum + r.userIds.length, 0);
  const reply = message.replyToId ? state.threads[conversationId]?.items.find((m) => m.id === message.replyToId) : undefined;
  const replyMedia = !reply?.deletedAt && message.body?.replyMediaId
    ? (reply?.body?.attachments as AttachmentRef[] | undefined)?.find((item) => item.mediaId === message.body?.replyMediaId)
    : undefined;
  const replyThumb = embeddedThumb(replyMedia?.thumb);

  const menuItems = [
    { label: s.reply, icon: <Reply />, run: () => actions.reply(message), show: !deleted && !local },
    { label: s.copy, icon: <Copy />, run: () => actions.copy(text), show: !!text && !deleted },
    { label: locale === 'bn' ? 'ফরওয়ার্ড' : 'Forward', icon: <ReplyAll className="-scale-x-100" />, run: () => actions.forward(message), show: canForward(message) },
    { label: s.edit, icon: <Pencil />, run: () => actions.edit(message), show: canEdit },
    { label: locale === 'bn' ? 'পোল সম্পাদনা করুন' : 'Edit poll', icon: <Pencil />, run: () => actions.edit(message), show: canEditPoll },
    { label: message.starred ? s.unstar : s.star, icon: message.starred ? <StarOff /> : <Star />, run: () => actions.star(message), show: !deleted && !local },
    { label: pinned ? s.unpin : s.pin, icon: pinned ? <PinOff /> : <Pin />, run: () => actions.pin(message, !pinned), show: canManagePins && message.kind !== 'system' && !deleted && !local },
    { label: s.info, icon: <Info />, run: () => actions.info(message), show: mine && !local && !deleted },
    {
      label: locale === 'bn' ? `${nameOf(state, message.senderId, s.you)}-কে মেসেজ` : `Message ${nameOf(state, message.senderId, s.you)}`,
      icon: <MessageCircle />,
      run: () => void startDirect(message.senderId).then((id) => router.push(`/app?c=${id}`, { scroll: false }), () => undefined),
      show: !mine && !deleted && message.kind !== 'system' && state.conversations[conversationId]?.kind === 'group',
    },
    { label: locale === 'bn' ? 'নির্বাচন করুন' : 'Select message', icon: <SquareCheck />, run: () => actions.select(message), show: !local },
    { label: s.delete, icon: <Trash2 />, run: () => actions.remove(message), show: !local || message.local === 'failed', danger: true },
  ].filter((item) => item.show);

  const time = (
    <span className={clsx('flex flex-wrap items-center justify-end gap-1 text-[0.68rem] select-none', photo
      ? clsx('pointer-events-none absolute bottom-1.5 z-10 max-w-[calc(100%_-_26px)] font-semibold text-white [text-shadow:0_1px_3px_rgb(0_0_0/0.6)]', mediaTail && mine ? 'right-4' : 'right-2.5')
      : 'ml-auto mt-1 w-fit', !photo && (gold && !pollWithMeta ? 'text-[var(--bubble-out-meta)]' : 'text-muted'), emojiOnly && 'rounded-full bg-surface/90 px-2 py-0.5 text-subtle')}>
      {message.starred && <Star className="size-3 fill-current" aria-label={s.star} />}
      {message.expiresAt && <Clock className="size-3" aria-hidden />}
      {message.editedAt && !deleted && <span>{s.edited}</span>}
      <time dateTime={message.createdAt}>{timeOf(message.createdAt, locale)}</time>
      {mine && !deleted && (message.local === 'failed' ? <AlertCircle className="size-3.5" /> : <Ticks
        state={state} conversationId={conversationId} messageId={message.id}
        seenOutline={photo ? 'var(--chat-receipt-outline-ink)' : emojiOnly || pollWithMeta ? undefined : 'var(--bubble-receipt-outline)'} />)}
    </span>
  );

  return (
    <div
      ref={box}
      id={`m-${message.id}`}
      className={clsx('group/msg relative flex px-3 sm:px-6', mine ? 'justify-end' : 'justify-start', firstOfRun ? 'mt-2' : 'mt-0.5')}
      onDoubleClick={(event) => {
        if (!(event.target instanceof Element) || !event.currentTarget.contains(event.target) || event.target.closest('button, a')) return;
        if (!deleted && !local) actions.react(message, myReaction === '❤️' ? null : '❤️');
      }}
    >
      {isGroup && !mine && <span className="mr-3 w-[26px] shrink-0 pt-0.5">
        {firstOfRun && <Avatar name={nameOf(state, message.senderId, s.you)} src={state.profiles[message.senderId]?.avatarUrl} size={26} />}
      </span>}
      <div className={clsx('relative flex min-w-0 max-w-[min(84%,38rem)] flex-col', mine ? 'items-end' : 'items-start')}>
        <motion.div
          initial={local ? { opacity: 0, y: 8, scale: 0.98 } : false}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          className={clsx(
            'relative min-w-[5rem] max-w-full text-[0.95rem] leading-relaxed chat-bubble-surface',
            bare ? '!bg-transparent p-0 !shadow-none' : media || pollWithMeta ? 'p-1' : 'px-3 pt-1.5 pb-1',
            emojiOnly && '!bg-transparent px-1 !shadow-none',
            gold ? 'chat-bubble-out' : 'chat-bubble-in',
            gold && !pollWithMeta ? 'text-[var(--bubble-out-text)]' : 'text-text',
            pollWithMeta && 'chat-poll-bubble',
            !emojiOnly && !bare && firstOfRun && 'chat-bubble-first',
            'rounded-[1.125rem]',
            highlighted && 'ring-2 ring-[var(--ring)]',
            message.local === 'failed' && 'ring-2 ring-danger/60',
          )}
        >
          {named && <button type="button" onClick={() => setProfileId(message.senderId)} className={clsx('block text-left text-[0.8rem] font-medium hover:underline focus-visible:underline', bare ? 'mb-1 px-1' : 'mb-0.5', photo && !bare && 'px-1.5', senderTone(message.senderId))}>{nameOf(state, message.senderId, s.you)}</button>}
          {message.forwardedCount > 0 && !deleted && (
            <p className="mb-0.5 flex items-center gap-1 text-xs font-medium">
              <ReplyAll className="size-3.5 -scale-x-100" aria-hidden />
              {s.forwarded}
            </p>
          )}
          {message.replyToId && !deleted && (
            <button
              onClick={() => actions.jumpTo(message.replyToId!)}
              className={clsx('mb-1 flex w-full items-center gap-2 rounded-lg border-l-4 px-2.5 py-1.5 text-left text-[0.82rem]', gold && !pollWithMeta ? 'border-[var(--bubble-ink-70)] bg-[color-mix(in_srgb,var(--bubble-out-inset)_6%,transparent)]' : 'border-brand bg-surface-2')}
            >
              <span className="min-w-0 flex-1">
                <span className={clsx('block text-xs font-medium', gold && !pollWithMeta ? 'text-[var(--bubble-out-text)]' : 'text-brand')}>{reply ? nameOf(state, reply.senderId, s.you) : '…'}</span>
                <span className="line-clamp-2">{replyMedia?.name ?? (reply ? previewText(state, reply, reply.body, s) : '…')}</span>
              </span>
              {replyThumb && <img src={replyThumb} alt="" className="size-9 shrink-0 rounded-md object-cover" />}
            </button>
          )}
          {deleted ? (
            <p className="flex items-center gap-1.5 text-[0.92rem]">
              <Ban className="size-4" aria-hidden />
              {mine ? s.deletedByMe : s.deleted}
            </p>
          ) : message.body ? (
            <>
              {media && attachments ? <div className="relative">
                <div className={clsx('relative overflow-hidden',
                mediaTail ? (mine ? 'chat-media-tail-out' : 'chat-media-tail-in') : bare ? 'rounded-[1.125rem]' : 'rounded-[0.875rem]')}>
                {attachments.length > 1
                  ? <PhotoAlbum attachments={attachments} uploading={uploading} kind={message.kind} onOpen={openMedia} />
                  : message.kind === 'video'
                    ? <VideoAttachment attachment={attachments[0]!} uploading={uploading} onOpen={() => openMedia(attachments[0]!)} />
                    : <ImageAttachment attachment={attachments[0]!} uploading={uploading} onOpen={() => openMedia(attachments[0]!)} />}
                {gallery && <MediaGallery conversationId={conversationId} messageId={message.id} kind={message.kind} attachment={gallery} onClose={() => setGallery(null)} />}
                {photo && <span className="pointer-events-none absolute inset-x-0 bottom-0 h-12 bg-gradient-to-b from-transparent to-black/45" aria-hidden />}
                {photo && time}
                </div>
                {quickForward}
              </div> : !!attachments?.length && <div className="relative">
                {attachments.map((attachment) =>
                message.kind === 'video' ? (
                  <VideoAttachment key={attachment.mediaId} attachment={attachment} uploading={uploading} />
                ) : message.kind === 'voice' ? (
                  <VoiceAttachment key={attachment.mediaId} attachment={attachment} uploading={uploading} mine={mine} senderId={message.senderId}
                    conversationId={conversationId} messageId={message.id} meta={voiceWithMeta ? time : undefined} />
                ) : (
                  <DocumentAttachment key={attachment.mediaId} attachment={attachment} uploading={uploading} mine={gold} delivery={message.local} />
                ),
                )}
                {quickForward}
              </div>}
              {poll && <PollView poll={poll} conversationId={conversationId} messageId={message.id} revision={message.editedAt ?? null} votes={message.pollVotes ?? []} mine={mine} meta={pollWithMeta ? time : undefined} />}
              {linkPreview && <LinkPreviewCard key={linkPreview.url} preview={linkPreview} mine={mine} />}
              {text && <p className={clsx('break-words font-normal [letter-spacing:normal] whitespace-pre-wrap', media && 'px-1.5 pt-1', emojiOnly && 'text-5xl leading-tight')}>{linkify(text, mentions, me, setProfileId)}</p>}
            </>
          ) : (
            <p className="flex items-center gap-1.5 text-[0.9rem] leading-snug">
              <Lock className="size-4" aria-hidden />
              {message.unreadable === 'not_for_this_device' ? s.notForDevice : s.decryptFailed}
            </p>
          )}
          {!photo && !voiceWithMeta && !pollWithMeta && <span className={clsx(media && 'block px-1.5')}>{time}</span>}
        </motion.div>

        {message.local === 'failed' && (
          canRetrySend(message) ? <button onClick={() => actions.retry(message)} className="mt-1 text-xs font-semibold text-danger hover:underline">
            {s.failed}
          </button> : <span className="mt-1 text-xs font-semibold text-danger">{message.kind === 'text' ? s.failed : (locale === 'bn' ? 'ফাইলটি আবার বেছে নিন' : 'Choose the file again to resend')}</span>
        )}

        {reactionTotal > 0 && (
          <button
            type="button"
            onClick={() => setReactors(true)}
            aria-label={locale === 'bn' ? 'রিঅ্যাকশন দেখুন' : 'See reactions'}
            aria-haspopup="dialog"
            className="relative z-10 mx-1 -mt-1.5 flex min-h-9 min-w-11 items-start justify-center rounded-full focus-visible:outline-2 focus-visible:outline-brand"
          >
            <span className={clsx('flex items-center gap-1 rounded-full border border-border bg-surface px-2 py-0.5 text-sm transition-colors hover:bg-surface-2', myReaction && 'ring-1 ring-brand/40')}>
              {message.reactions.slice(0, 3).map((reaction) => <span key={reaction.emoji}>{reaction.emoji}</span>)}
              {reactionTotal > 1 && <span className="text-xs text-muted">{reactionTotal.toLocaleString(locale === 'bn' ? 'bn-BD' : 'en')}</span>}
            </span>
          </button>
        )}
        {reactors && <ReactorsDialog message={message} onClose={closeReactors} onRemove={() => actions.react(message, null)} />}
        {profileId && <MemberProfileDialog key={profileId} userId={profileId} onClose={closeProfile} />}

        {/* Hover actions */}
        {!deleted && !local && (
          <div className={clsx('absolute top-1 flex items-center gap-0.5 opacity-0 transition-opacity group-hover/msg:opacity-100 focus-within:opacity-100', mine ? '-left-20' : '-right-20', (menu || picker) && 'opacity-100')}>
            <button aria-label={s.react} onClick={() => { setPicker((v) => !v); setMenu(false); }} className="inline-flex size-8 items-center justify-center rounded-full bg-surface text-muted shadow-soft hover:text-text">
              <SmilePlus className="size-4" />
            </button>
            <button aria-label={s.reply} onClick={() => actions.reply(message)} className="inline-flex size-8 items-center justify-center rounded-full bg-surface text-muted shadow-soft hover:text-text">
              <Reply className="size-4" />
            </button>
          </div>
        )}
        <button
          aria-label="Message options"
          aria-haspopup="menu"
          aria-expanded={menu}
          onClick={() => {
            // Open above the bubble when it sits near the bottom of the screen.
            const rect = box.current?.getBoundingClientRect();
            setUpward(!!rect && window.innerHeight - rect.top < 330);
            setMenu((v) => !v);
            setPicker(false);
          }}
          className={clsx('absolute top-1 right-1 inline-flex size-6 items-center justify-center rounded-full opacity-0 transition-opacity group-hover/msg:opacity-100 focus:opacity-100', gold ? 'bg-[var(--bubble-out)] text-[var(--bubble-out-meta)]' : 'bg-surface text-muted', menu && 'opacity-100')}
        >
          <ChevronDown className="size-4" />
        </button>

        <AnimatePresence>
          {picker && (
            <motion.div
              initial={{ opacity: 0, scale: 0.9, y: 6 }}
              animate={{ opacity: 1, scale: 1, y: 0 }}
              exit={{ opacity: 0, scale: 0.9, y: 6 }}
              className={clsx('glass absolute bottom-full z-30 mb-2 flex gap-1 rounded-full border border-border p-1.5 shadow-float', mine ? 'right-0' : 'left-0')}
              role="menu"
              aria-label={s.react}
            >
              {QUICK_REACTIONS.map((emoji) => (
                <button
                  key={emoji}
                  role="menuitem"
                  onClick={() => {
                    actions.react(message, myReaction === emoji ? null : emoji);
                    setPicker(false);
                  }}
                  className={clsx('inline-flex size-10 items-center justify-center rounded-full text-2xl transition-transform hover:scale-125', myReaction === emoji && 'bg-brand-soft')}
                >
                  {emoji}
                </button>
              ))}
            </motion.div>
          )}
          {menu && (
            <motion.div
              role="menu"
              initial={{ opacity: 0, scale: 0.95 }}
              animate={{ opacity: 1, scale: 1 }}
              exit={{ opacity: 0, scale: 0.95 }}
              transition={{ duration: 0.12 }}
              className={clsx('absolute z-30 min-w-48 rounded-2xl border border-border bg-surface p-1.5 shadow-float', upward ? 'bottom-full mb-1' : 'top-8', mine ? 'right-0' : 'left-0')}
            >
              {menuItems.map((item) => (
                <button
                  key={item.label}
                  role="menuitem"
                  onClick={() => {
                    setMenu(false);
                    item.run();
                  }}
                  className={clsx('flex w-full items-center gap-3 rounded-xl px-3 py-2 text-left text-sm font-medium [&_svg]:size-4', item.danger ? 'text-danger hover:bg-danger-soft' : 'hover:bg-surface-2')}
                >
                  <span className={item.danger ? '' : 'text-muted'}>{item.icon}</span>
                  {item.label}
                </button>
              ))}
            </motion.div>
          )}
        </AnimatePresence>
      </div>
    </div>
  );
});

const tones = ['text-indigo-500', 'text-fuchsia-500', 'text-emerald-600', 'text-amber-600', 'text-sky-600', 'text-rose-500', 'text-teal-600', 'text-violet-500'];
const senderTone = (id: string) => tones[Number(BigInt(id) % BigInt(tones.length))];
