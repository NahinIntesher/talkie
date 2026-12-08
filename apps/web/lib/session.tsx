'use client';

import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import type { Me, OtpVerified } from '@talkie/contracts';
import { ApiError, api, refreshSession, refreshSessionResult, tokenStore } from './api';
import { unregisterWebPush } from './push';
import { forgetDeviceKeys } from './chat/keys';
import { clearDrafts } from './chat/drafts';

type Status = 'loading' | 'reconnecting' | 'signed_out' | 'signed_in';

interface Session {
  status: Status;
  user: Me | null;
  reconnect: () => void;
  /** Called after a successful code check or sign-up. */
  signedIn: (result: Extract<OtpVerified, { status: 'signed_in' }>) => void;
  signOut: () => Promise<void>;
  updateUser: (patch: Partial<Me>) => void;
}

const Context = createContext<Session | null>(null);

async function loadMe(): Promise<Me> {
  const [{ profile }, account] = await Promise.all([
    api<{ profile: Omit<Me, 'email' | 'role'> }>('/users/me'),
    api<{ email: string; role: Me['role'] }>('/auth/account'),
  ]);
  return { ...profile, email: account.email, role: account.role };
}

export function SessionProvider({ children }: { children: ReactNode }) {
  const [status, setStatus] = useState<Status>('loading');
  const [user, setUser] = useState<Me | null>(null);
  const [attempt, setAttempt] = useState(0);
  const generation = useRef(0);
  const reconnect = useCallback(() => {
    setStatus('loading');
    setAttempt((value) => value + 1);
  }, []);

  useEffect(() => {
    tokenStore.onSignedOut(() => {
      tokenStore.set(null);
      generation.current++;
      setUser(null);
      setStatus('signed_out');
    });
    const run = ++generation.current;
    (async () => {
      const result = await refreshSessionResult();
      if (run !== generation.current) return;
      if (result !== 'refreshed') {
        setStatus(result === 'expired' ? 'signed_out' : 'reconnecting');
        return;
      }
      try {
        const me = await loadMe();
        if (run !== generation.current) return;
        setUser(me);
        setStatus('signed_in');
      } catch (error) {
        if (run === generation.current) setStatus(error instanceof ApiError && error.status === 401 ? 'signed_out' : 'reconnecting');
      }
    })();
    return () => {
      generation.current++;
      tokenStore.onSignedOut(null);
    };
  }, [attempt]);

  useEffect(() => {
    if (status !== 'reconnecting') return;
    window.addEventListener('online', reconnect);
    return () => window.removeEventListener('online', reconnect);
  }, [status, reconnect]);

  // Keep the access token fresh while the tab is open (tokens live 15 minutes).
  useEffect(() => {
    if (status !== 'signed_in') return;
    const timer = setInterval(() => void refreshSession(), 12 * 60_000);
    const onVisible = () => document.visibilityState === 'visible' && void refreshSession();
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [status]);

  const signedIn = useCallback((result: Extract<OtpVerified, { status: 'signed_in' }>) => {
    generation.current++;
    tokenStore.set(result.tokens);
    setUser(result.user);
    setStatus('signed_in');
  }, []);

  const signOut = useCallback(async () => {
    await unregisterWebPush();
    try {
      await api('/auth/logout', { method: 'POST' });
    } catch {}
    tokenStore.set(null);
    await forgetDeviceKeys();
    clearDrafts();
    generation.current++;
    setUser(null);
    setStatus('signed_out');
  }, []);

  const updateUser = useCallback((patch: Partial<Me>) => setUser((current) => (current ? { ...current, ...patch } : current)), []);

  const value = useMemo(() => ({ status, user, reconnect, signedIn, signOut, updateUser }), [status, user, reconnect, signedIn, signOut, updateUser]);
  return <Context.Provider value={value}>{children}</Context.Provider>;
}

export function useSession(): Session {
  const value = useContext(Context);
  if (!value) throw new Error('useSession must be used inside SessionProvider');
  return value;
}
