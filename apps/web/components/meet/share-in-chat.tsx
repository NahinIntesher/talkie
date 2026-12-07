'use client';

import { ChatPicker } from '@/components/chat/chat-picker';
import { useToast } from '@/components/ui/toast';
import { useI18n } from '@/lib/i18n';
import { conversationTitle, useChat } from '@/lib/chat/store';
import { sendText } from '@/lib/chat/engine';

/** Sends a meeting's link to chats you pick, as a normal message that opens the meeting. */
export function ShareMeetingInChat({ meeting, onClose }: { meeting: { code: string; title?: string | null } | null; onClose: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const toast = useToast();
  const state = useChat();
  const link = meeting ? `${typeof location === 'undefined' ? '' : location.origin}/meet/${meeting.code}` : '';
  const text = meeting ? [meeting.title?.trim() || (bn ? 'মিটিংয়ে যোগ দিন' : 'Join my meeting'), link].join('\n') : '';
  return (
    <ChatPicker
      open={!!meeting}
      title={bn ? 'চ্যাটে শেয়ার করুন' : 'Share in chat'}
      preview={text}
      onClose={onClose}
      onPick={(targets) => {
        void (async () => {
          let failed = 0;
          for (const target of targets) {
            try { await sendText(target.id, text); } catch { failed++; }
          }
          const one = targets.length === 1 ? conversationTitle(state, targets[0]!, bn ? 'আপনি' : 'You') : null;
          if (failed) toast(bn ? 'সব চ্যাটে পাঠানো যায়নি' : 'Couldn’t send to every chat', 'error');
          else toast(bn ? (one ? `${one}-কে পাঠানো হয়েছে` : `${targets.length.toLocaleString('bn-BD')}টি চ্যাটে পাঠানো হয়েছে`) : (one ? `Sent to ${one}` : `Sent to ${targets.length} chats`), 'success');
        })();
      }}
    />
  );
}
