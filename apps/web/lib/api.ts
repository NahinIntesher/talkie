import type { ErrorBody, SessionTokens } from '@talkie/contracts';

/** An API failure with the server's error code, ready to show to the user. */
export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly details?: Record<string, unknown>,
  ) {
    super(message);
    this.name = 'ApiError';
  }
}

let accessToken: string | null = null;
type RefreshResult = 'refreshed' | 'expired' | 'retry';
let refreshing: Promise<RefreshResult> | null = null;
let sessionGeneration = 0;
let onSignedOut: (() => void) | null = null;

export const tokenStore = {
  set(tokens: SessionTokens | null) {
    sessionGeneration++;
    refreshing = null;
    accessToken = tokens?.accessToken ?? null;
  },
  get: () => accessToken,
  onSignedOut(handler: (() => void) | null) {
    onSignedOut = handler;
  },
};

const BASE_HEADERS = { 'x-talkie-client': 'web', accept: 'application/json' } as const;

/** Exchanges the HttpOnly refresh cookie for a new access token. Concurrent callers share one request. */
export function refreshSessionResult(): Promise<RefreshResult> {
  if (refreshing) return refreshing;
  const generation = sessionGeneration;
  const task = (async (): Promise<RefreshResult> => {
    try {
      const response = await fetch('/api/auth/refresh', { method: 'POST', headers: BASE_HEADERS, credentials: 'include', signal: AbortSignal.timeout(10_000) });
      const body = await response.json();
      if (generation !== sessionGeneration) return 'retry';
      if (!response.ok) {
        const code = (body as ErrorBody | null)?.error?.code;
        if ((response.status === 401 && (code === 'unauthorized' || code === 'session_revoked')) ||
            (response.status === 403 && code === 'forbidden')) {
          accessToken = null;
          return 'expired';
        }
        return 'retry';
      }
      const token = (body as { tokens?: SessionTokens } | null)?.tokens?.accessToken;
      if (typeof token !== 'string' || !token) return 'retry';
      accessToken = token;
      return 'refreshed';
    } catch {
      return 'retry';
    }
  })();
  refreshing = task;
  void task.then(() => { if (refreshing === task) refreshing = null; });
  return task;
}

export async function refreshSession(): Promise<boolean> {
  return await refreshSessionResult() === 'refreshed';
}

interface RequestOptions {
  method?: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
  body?: unknown;
  signal?: AbortSignal;
}

export async function api<T>(path: string, options: RequestOptions = {}, retried = false): Promise<T> {
  const headers: Record<string, string> = { ...BASE_HEADERS };
  if (options.body !== undefined) headers['content-type'] = 'application/json';
  if (accessToken) headers.authorization = `Bearer ${accessToken}`;
  let response: Response;
  try {
    response = await fetch(`/api${path}`, {
      method: options.method ?? 'GET',
      headers,
      body: options.body === undefined ? undefined : JSON.stringify(options.body),
      credentials: 'include',
      signal: options.signal,
    });
  } catch (error) {
    if ((error as Error).name === 'AbortError') throw error;
    throw new ApiError(0, 'network', 'network');
  }
  const text = await response.text().catch((error: Error) => {
    if (error.name === 'AbortError') throw error;
    throw new ApiError(0, 'network', 'network');
  });
  const isHtml = response.headers.get('content-type')?.includes('text/html');
  if ((response.status === 403 && /^\s*\{\s*"message"\s*:\s*"Access denied by Imunify360 bot-protection\./.test(text)) ||
      (isHtml && text.includes('Please wait while your request is being verified'))) {
    throw new ApiError(response.status, 'hosting_verification', 'Talkie can’t be reached from this network right now. Try again in a moment, or switch to mobile data.');
  }
  let data: unknown;
  try {
    data = text ? (JSON.parse(text) as unknown) : {};
  } catch {
    throw new ApiError(response.status, 'invalid_response', 'Talkie could not read the server response. Try again.');
  }
  if (response.status === 401 && !retried && !path.startsWith('/auth/otp') && !path.startsWith('/auth/refresh')) {
    const result = await refreshSessionResult();
    if (result === 'refreshed') return api<T>(path, options, true);
    if (result === 'retry') throw new ApiError(503, 'session_refresh_unavailable', 'Could not reconnect. Try again.');
    onSignedOut?.();
  }
  if (!response.ok) {
    const error = (data as ErrorBody | null)?.error ?? { code: 'internal', message: 'error' };
    throw new ApiError(response.status, error.code, error.message, error.details);
  }
  return data as T;
}

/** For reads and writes that carry an idempotency key. */
export async function retryTemporary<T>(request: () => Promise<T>): Promise<T> {
  try {
    return await request();
  } catch (error) {
    if (!(error instanceof ApiError) || error.code === 'hosting_verification' || ![0, 502, 503, 504].includes(error.status)) throw error;
    await new Promise((resolve) => setTimeout(resolve, 450));
    return request();
  }
}
