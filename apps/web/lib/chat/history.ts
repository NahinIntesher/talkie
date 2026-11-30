import { newPinSalt, newRecoveryCode, openSecret, pinKeys, ready, safetyNumber, sealSecret, recoveryPair, unwrapRecovery, wrapRecovery, type DeviceKeyPair } from '@talkie/e2ee';
import { api, ApiError } from '../api';
import { deviceKeys, senderKeys } from './keys';

interface TransferPage {
  keys: Array<{ messageId: string; nonce: string; keySenderDeviceId: string; sealedKey: string }>;
  nextBefore: string | null;
}

export function historyTransferCode() {
  const current = deviceKeys();
  return current ? `${current.deviceId}.${current.pair.publicKey}` : null;
}

export const historyApprovalCode = (identityKey: string) => safetyNumber(identityKey, identityKey).replaceAll(' ', '').slice(0, 12);

export async function recoverHistory(code: string, setup: boolean) {
  const pair = recoveryPair(code);
  const { backup } = await api<{ backup: { deviceId: string; identityKey: string } | null }>('/chat/history/backup',
    setup ? { method: 'PUT', body: { identityKey: pair.publicKey } } : {});
  if (!backup || backup.identityKey !== pair.publicKey) throw new Error('The recovery key does not match this account.');
  const current = historyTransferCode();
  if (!current) throw new Error('Your device is still connecting.');
  const saved = await transferHistory(`${backup.deviceId}.${backup.identityKey}`, 'backup');
  const restored = await transferHistory(current, 'restore', pair);
  return { saved, restored };
}

export async function transferHistory(code: string, purpose?: 'backup' | 'restore', source?: DeviceKeyPair) {
  const match = /^([1-9]\d{0,19})\.([A-Za-z0-9_-]{43})$/.exec(code.trim());
  const current = deviceKeys();
  if (!match || !current || (!purpose && match[1] === current.deviceId)) throw new Error('Use the transfer code from your other device.');
  const target = { deviceId: match[1]!, identityKey: match[2]! };
  let before: string | null = null;
  let added = 0;
  let unreadable = 0;
  do {
    if (deviceKeys()?.deviceId !== current.deviceId) throw new Error('The source device changed.');
    const query = new URLSearchParams({ ...target, ...(purpose ? { purpose } : {}), ...(before ? { before } : {}) });
    const page: TransferPage = await api(`/chat/history/transfer?${query}`);
    const known = await senderKeys(page.keys.map((key) => key.keySenderDeviceId));
    const keys = page.keys.flatMap(({ messageId, nonce, keySenderDeviceId, sealedKey }) => {
      const sender = keySenderDeviceId === current.deviceId ? current.pair.publicKey : known.get(keySenderDeviceId);
      try {
        if (!sender) throw new Error('Missing sender key');
        const secret = openSecret(sealedKey, sender, source ?? current.pair);
        return [{ messageId, nonce, sealedKey: sealSecret(secret, current.pair, [target])[0]!.sealedKey }];
      } catch {
        unreadable++;
        return [];
      }
    });
    if (keys.length) {
      const result = await api<{ added: number }>('/chat/history/transfer', { method: 'POST', body: { target, purpose, keys } });
      added += result.added;
    }
    before = page.nextBefore;
  } while (before);
  if (!purpose) await api('/chat/history/requests/complete', { method: 'POST', body: { ...target, transferred: added > 0 } });
  return { added, unreadable };
}

// ───────── Backup PIN (same flow as apps/mobile/lib/chat/history.dart) ─────────

export interface PinStatus { isSet: boolean; canManage: boolean; salt: string | null; attemptsLeft: number }

export async function pinStatus(): Promise<PinStatus> {
  const result = await api<{ pin: { salt: string; attemptsLeft: number } | null; canManage: boolean }>('/chat/history/pin');
  return { isSet: !!result.pin, canManage: result.canManage, salt: result.pin?.salt ?? null, attemptsLeft: result.pin?.attemptsLeft ?? 0 };
}

/** The recovery key behind the PIN. A wrong PIN throws ApiError bad_request with details.attemptsLeft. */
export async function unlockPin(pin: string): Promise<string> {
  await ready();
  const status = await pinStatus();
  if (!status.salt) throw new ApiError(404, 'not_found', 'No backup PIN is set for this account.');
  const keys = pinKeys(pin, status.salt);
  const result = await api<{ wrapped: string; serverKey: string }>('/chat/history/pin/unlock', { method: 'POST', body: { authKey: keys.authKey } });
  return unwrapRecovery(result.wrapped, keys.wrapSeed, result.serverKey);
}

export class RecoveryKeyNeeded extends Error {}

/** Sets or changes the PIN, then backs up every chat this device can read. */
export async function setupPin(pin: string, currentCode?: string) {
  await ready();
  const { backup } = await api<{ backup: { identityKey: string } | null }>('/chat/history/backup');
  const code = currentCode ?? (backup ? null : newRecoveryCode());
  if (!code) throw new RecoveryKeyNeeded('Enter your recovery key to move it under the PIN.');
  const pair = recoveryPair(code);
  if (backup && backup.identityKey !== pair.publicKey) throw new Error('The recovery key does not match this account.');
  const salt = newPinSalt();
  const { serverKey } = await api<{ serverKey: string }>('/chat/history/pin/prepare', { method: 'POST', body: { salt } });
  const keys = pinKeys(pin, salt);
  await api('/chat/history/pin', { method: 'PUT', body: { salt, authKey: keys.authKey, wrapped: wrapRecovery(code, keys.wrapSeed, serverKey), identityKey: pair.publicKey } });
  return recoverHistory(code, false);
}

export async function restoreWithPin(pin: string) {
  return recoverHistory(await unlockPin(pin), false);
}
