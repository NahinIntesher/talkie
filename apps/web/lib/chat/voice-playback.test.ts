import { afterEach, describe, expect, it, vi } from 'vitest';
import type { AttachmentRef } from '@talkie/contracts';
import { useChat, type ChatMessage } from './store';

vi.mock('./media', () => ({
  cachedAttachment: () => undefined,
  openAttachment: async (attachment: AttachmentRef) => 'blob:' + attachment.mediaId,
}));

class TestAudio extends EventTarget {
  static instance: TestAudio;
  paused = true;
  ended = false;
  currentTime = 0;
  duration = 2;
  playbackRate = 1;
  set src(_url: string) {
    this.ended = false;
    this.currentTime = 0;
  }
  constructor() { super(); TestAudio.instance = this; }
  async play() { this.paused = false; this.dispatchEvent(new Event('play')); }
  pause() { this.paused = true; this.dispatchEvent(new Event('pause')); }
  removeAttribute() {}
  load() {}
  finish() {
    this.paused = true;
    this.ended = true;
    this.dispatchEvent(new Event('ended'));
  }
}

const voice = (mediaId: string): AttachmentRef => ({
  mediaId, key: 'fixture', header: 'fixture', mime: 'audio/webm', name: 'voice.webm', size: 1, durationMs: 2000,
});

describe('voice playback', () => {
  afterEach(() => {
    useChat.setState({ threads: {} });
    vi.unstubAllGlobals();
  });

  it('reuses the player and speed through adjacent notes, and stops at a text message', async () => {
    vi.stubGlobal('Audio', TestAudio);
    const { toggleVoice, cycleVoiceSpeed, useVoicePlayback, stopVoice } = await import('./voice-playback');
    const first = voice('01'), second = voice('02'), fourth = voice('04');
    const items = [first, second, undefined, fourth].map((attachment, index) => ({
      id: String(index + 1), kind: attachment ? 'voice' : 'text',
      body: attachment ? { v: 1, attachments: [attachment] } : { v: 1, text: 'Hello' },
    })) as ChatMessage[];
    useChat.setState({ threads: { chat: { items, hasMore: false, loaded: true } } });
    await toggleVoice('chat', '1', first);
    const element = TestAudio.instance;
    for (const speed of [1.5, 2, 0.5]) {
      cycleVoiceSpeed();
      expect(element.playbackRate).toBe(speed);
    }
    element.finish();
    await vi.waitFor(() => expect(useVoicePlayback.getState()).toMatchObject({ messageId: '2', playing: true }));
    expect(TestAudio.instance).toBe(element);
    expect(element.playbackRate).toBe(0.5);
    element.finish();
    expect(useVoicePlayback.getState()).toMatchObject({ messageId: '2', playing: false, position: 0 });
    stopVoice('chat');
  });
});
