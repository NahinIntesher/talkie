'use client';

/**
 * Sends crashes and unhandled errors to the server log (the notify service), so problems people hit are seen.
 * Only the error and the page path go out: never message text, keys or query strings. At most a few per minute,
 * and the same error once.
 */
const seen = new Set<string>();
let sentThisMinute = 0;
let minuteStart = 0;

export function reportError(error: unknown) {
  if (typeof window === 'undefined') return;
  const message = (error instanceof Error ? error.message : String(error ?? '')).trim().slice(0, 500);
  if (!message) return;
  const stack = error instanceof Error ? (error.stack ?? '').slice(0, 4000) : '';
  const key = `${message}|${stack.slice(0, 200)}`;
  const now = Date.now();
  if (now - minuteStart > 60_000) {
    minuteStart = now;
    sentThisMinute = 0;
  }
  if (seen.has(key) || sentThisMinute >= 5) return;
  seen.add(key);
  sentThisMinute++;
  void fetch('/api/notify/client-errors', {
    method: 'POST',
    keepalive: true,
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ platform: 'web', message, stack, path: window.location.pathname.slice(0, 200) }),
  }).catch(() => {});
}

/** Catches what nothing else handled. Returns the cleanup. */
export function watchErrors(): () => void {
  const onError = (event: ErrorEvent) => reportError(event.error ?? event.message);
  const onRejection = (event: PromiseRejectionEvent) => reportError(event.reason);
  window.addEventListener('error', onError);
  window.addEventListener('unhandledrejection', onRejection);
  return () => {
    window.removeEventListener('error', onError);
    window.removeEventListener('unhandledrejection', onRejection);
  };
}
