'use client';

import clsx from 'clsx';
import { PhoneIncoming, PhoneMissed, PhoneOutgoing, Video } from 'lucide-react';
import { useI18n } from '@/lib/i18n';
import { nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { timeOf } from '@/lib/chat/strings';
import { startCall } from '@/lib/call/engine';
import { useToast } from '@/components/ui/toast';
import { callText } from './text';
import { Avatar } from '@/components/ui/primitives';

/** A call in the chat history: icon, outcome, length, and a button to call back. */
export function CallLine({ message, isGroup }: { message: ChatMessage; isGroup: boolean }) {
  const { locale } = useI18n();
  const toast = useToast();
  const event = message.systemEvent!;
  const call = event.call!;
  const me = useChat((s) => s.me?.userId);
  const caller = useChat((s) => nameOf(s, event.actorId));
  const avatar = useChat((s) => s.profiles[event.actorId]?.avatarUrl);
  const mine = event.actorId === me;
  const missed = !call.durationSeconds && ['missed', 'cancelled', 'busy', 'declined'].includes(call.outcome);
  const Icon = call.media === 'video' ? Video : missed && !mine ? PhoneMissed : mine ? PhoneOutgoing : PhoneIncoming;
  return (
    <div className={clsx('my-2 flex items-start px-3 sm:px-6', mine ? 'justify-end' : 'justify-start')} id={`m-${message.id}`}>
      {isGroup && !mine && <span className="mr-3 shrink-0 pt-0.5"><Avatar name={caller} src={avatar} size={26} /></span>}
      <button
        onClick={() => void startCall(message.conversationId, call.media).then((error) => error && toast(error, 'error'))}
        className={clsx('chat-bubble-surface chat-bubble-first relative min-w-0 max-w-[84%] rounded-[1.125rem] p-[3px] text-left',
          mine ? 'chat-bubble-out text-[var(--bubble-out-text)]' : 'chat-bubble-in text-text')}
        aria-label={locale === 'bn' ? 'আবার কল করুন' : 'Call back'}
      >
        <span className={clsx('flex items-center gap-2.5 rounded-[0.82rem] border px-2.5 py-2',
          mine ? 'border-[var(--bubble-ink-25)] bg-[color-mix(in_srgb,var(--bubble-out-text)_4%,transparent)]' : 'border-border bg-surface-2/45')}>
          <span className={clsx('inline-flex size-9 shrink-0 items-center justify-center rounded-full', missed && !mine ? 'bg-danger-soft text-danger' : mine ? 'bg-[var(--bubble-ink-12)]' : 'bg-brand-soft text-brand')}>
            <Icon className="size-5" aria-hidden />
          </span>
          <span className="min-w-0">
            <span className={clsx('block text-sm font-semibold', missed && !mine && 'text-danger')}>{callText(event, mine, locale)}</span>
          </span>
          <time dateTime={message.createdAt} className={clsx('ml-auto shrink-0 self-end text-[0.68rem]', mine ? 'text-[var(--bubble-out-meta)]' : 'text-muted')}>{timeOf(message.createdAt, locale)}</time>
        </span>
      </button>
    </div>
  );
}
