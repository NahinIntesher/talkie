import { describe, expect, it } from 'vitest';
import { buildFcmPayload, type PushMessage } from '../services/notify/src/fcm.ts';

function chat(ciphertext: string): PushMessage {
  return {
    title: 'Maya', body: 'New message', channel: 'messages', tag: '123',
    data: { type: 'message', conversationId: '123', deviceId: '456', c: ciphertext, n: 'nonce', k: 'key', sd: '789', si: 'sender' },
  };
}

describe('Firebase push payloads', () => {
  it('delivers an alert even when the encrypted preview is over the Firebase limit', () => {
    const { message } = buildFcmPayload('device', chat('a'.repeat(5000)), true);
    expect(message.data).toEqual({ type: 'message', conversationId: '123', deviceId: '456', title: 'Maya', body: 'New message' });
    expect(message).not.toHaveProperty('notification');
    expect(message.android).not.toHaveProperty('collapse_key');
    expect(message.android.priority).toBe('HIGH');
  });

  it('keeps a short encrypted preview and the notification fallback for older clients', () => {
    const { message } = buildFcmPayload('device', chat('sealed-content'), false);
    expect(message.data.c).toBe('sealed-content');
    expect(message.notification?.body).toBe('New message');
    expect(message.android.notification?.tag).toBe('123');
  });

  it('coalesces ringing and cancellation for the same call as high-priority data', () => {
    for (const type of ['call', 'call-ended']) {
      const { message } = buildFcmPayload('device', {
        title: 'Talkie', body: 'Incoming call', channel: 'calls', tag: '123', ttlSeconds: 13,
        data: { type, callId: '123' },
      }, true);
      expect(message.android).toEqual({ priority: 'HIGH', ttl: '13s', collapse_key: '123' });
    }
  });
});
