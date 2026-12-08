'use client';

import { useEffect, type ReactNode } from 'react';
import { usePathname } from 'next/navigation';
import { MotionConfig } from 'motion/react';
import { I18nProvider, type Locale } from '@/lib/i18n';
import { SessionProvider, useSession } from '@/lib/session';
import { startChat, stopChat } from '@/lib/chat/engine';
import { resetStatus } from '@/lib/chat/status';
import { bindCalls, unbindCalls } from '@/lib/call/engine';
import { registerWebPush } from '@/lib/push';
import { resetMeet, useMeet } from '@/lib/meet/engine';
import { useCall } from '@/lib/call/engine';
import { ReturnBar } from '@/components/meet/return-bar';
import { CallOverlay } from '@/components/call/call-overlay';
import { RoomAudio } from '@/components/call/room-audio';
import { MessageBanner } from '@/components/chat/message-banner';
import { ThemeProvider } from '@/lib/theme';
import { Toaster } from '@/components/ui/toast';
import { watchErrors } from '@/lib/report-error';

export function Providers({ children, locale }: { children: ReactNode; locale: Locale }) {
  return (
    <ThemeProvider>
      <I18nProvider initial={locale}>
        <MotionConfig reducedMotion="user" transition={{ type: 'spring', stiffness: 380, damping: 32 }}>
          <SessionProvider>
            <Toaster>{children}<LiveSessions /></Toaster>
          </SessionProvider>
        </MotionConfig>
      </I18nProvider>
    </ThemeProvider>
  );
}

function LiveSessions() {
  const { status, user } = useSession();
  const userId = status === 'signed_in' ? user?.id : null;
  const pathname = usePathname();
  const code = useMeet(state => state.code);
  const phase = useMeet(state => state.phase);
  const room = useMeet(state => state.room);
  const inCall = useCall(state => !!state.session && state.session.phase !== 'ended');
  useKeepAwake(phase === 'in' || inCall);
  useEffect(() => watchErrors(), []);
  useEffect(() => {
    if (!userId) return;
    let active = true;
    let starting = false;
    let initialized = false;
    const initialize = async () => {
      if (starting || initialized) return;
      starting = true;
      try {
        await startChat(userId);
        if (!active) return;
        bindCalls();
        initialized = true;
        void registerWebPush();
      } catch {
        // Try again when the connection returns or the user comes back to the tab.
      } finally {
        starting = false;
      }
    };
    void initialize();
    window.addEventListener('online', initialize);
    window.addEventListener('focus', initialize);
    return () => {
      active = false;
      window.removeEventListener('online', initialize);
      window.removeEventListener('focus', initialize);
      unbindCalls();
      resetMeet();
      stopChat();
      resetStatus();
    };
  }, [userId]);
  if (!userId) return null;
  return <><CallOverlay /><MessageBanner key={userId} /><RoomAudio room={room} />
    {phase === 'in' && pathname !== `/meet/${code}` && <ReturnBar />}</>;
}

/** Keeps the screen on during a call or meeting; it is asked for again when the tab comes back. */
function useKeepAwake(on: boolean) {
  useEffect(() => {
    if (!on || !('wakeLock' in navigator)) return;
    let lock: WakeLockSentinel | null = null;
    let active = true;
    const request = async () => {
      if (!active || document.visibilityState !== 'visible' || (lock && !lock.released)) return;
      try {
        const next = await navigator.wakeLock.request('screen');
        if (active) lock = next; else void next.release();
      } catch {
        // Not allowed right now (battery saver, hidden tab): try again on the next visit.
      }
    };
    void request();
    document.addEventListener('visibilitychange', request);
    return () => {
      active = false;
      document.removeEventListener('visibilitychange', request);
      void lock?.release();
    };
  }, [on]);
}
