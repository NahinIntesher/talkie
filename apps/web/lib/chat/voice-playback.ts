import { create } from 'zustand';
import type { AttachmentRef } from '@talkie/contracts';
import { cachedAttachment, openAttachment } from './media';
import { useChat } from './store';

const speeds = [0.5, 1, 1.5, 2] as const;
type VoiceState = {
  messageId: string | null;
  loading: boolean;
  playing: boolean;
  failed: boolean;
  position: number;
  duration: number;
  speed: number;
};
const idle = { messageId: null, loading: false, playing: false, failed: false, position: 0, duration: 0 };
export const useVoicePlayback = create<VoiceState>(() => ({ ...idle, speed: 1 }));

let audio: HTMLAudioElement | undefined;
let conversation: string | null = null;
let generation = 0;

function player() {
  if (audio) return audio;
  const element = new Audio();
  element.preload = 'metadata';
  const sync = () => {
    if (!conversation || useVoicePlayback.getState().loading) return;
    useVoicePlayback.setState({
      playing: !element.paused && !element.ended,
      position: element.currentTime * 1000,
      duration: Number.isFinite(element.duration) ? element.duration * 1000 : useVoicePlayback.getState().duration,
    });
  };
  for (const event of ['play', 'pause', 'timeupdate', 'durationchange']) element.addEventListener(event, sync);
  element.addEventListener('ended', () => {
    if (!conversation || !element.ended) return;
    const state = useVoicePlayback.getState();
    const items = useChat.getState().threads[conversation]?.items ?? [];
    const at = items.findIndex((item) => item.id === state.messageId);
    const next = at < 0 ? undefined : items[at + 1];
    const attachment = next?.kind === 'voice' && !next.deletedAt && !next.local
      ? (next.body?.attachments as AttachmentRef[] | undefined)?.[0] : undefined;
    if (next && attachment?.key && !attachment.mediaId.startsWith('local-')) {
      void start(conversation, next.id, attachment);
    } else {
      useVoicePlayback.setState({ playing: false, position: 0 });
    }
  });
  element.addEventListener('error', () => {
    if (element.error && conversation) useVoicePlayback.setState({ failed: true, loading: false, playing: false });
  });
  audio = element;
  return element;
}

async function start(conversationId: string, messageId: string, attachment: AttachmentRef) {
  const run = ++generation;
  const element = player();
  element.pause();
  conversation = conversationId;
  useVoicePlayback.setState({ ...idle, messageId, loading: true, duration: attachment.durationMs ?? 0 });
  try {
    const url = await (cachedAttachment(attachment) ?? openAttachment(attachment));
    if (run !== generation) return;
    element.src = url;
    element.playbackRate = useVoicePlayback.getState().speed;
    await element.play();
    if (run === generation) useVoicePlayback.setState({ loading: false, playing: !element.paused });
  } catch {
    if (run === generation) useVoicePlayback.setState({ loading: false, playing: false, failed: true });
  }
}

export async function toggleVoice(conversationId: string, messageId: string, attachment: AttachmentRef) {
  const state = useVoicePlayback.getState();
  if (!audio || state.messageId !== messageId || state.failed) return start(conversationId, messageId, attachment);
  if (state.loading) return;
  if (state.playing) {
    audio.pause();
    return;
  }
  if (audio.ended) audio.currentTime = 0;
  const run = generation;
  try {
    await audio.play();
  } catch {
    if (run === generation) useVoicePlayback.setState({ playing: false, failed: true });
  }
}

export function seekVoice(position: number) {
  if (!audio || !Number.isFinite(audio.duration)) return;
  audio.currentTime = Math.min(audio.duration, Math.max(0, position / 1000));
  useVoicePlayback.setState({ position: audio.currentTime * 1000 });
}

export function cycleVoiceSpeed() {
  const speed = speeds[(speeds.findIndex((value) => value === useVoicePlayback.getState().speed) + 1) % speeds.length]!;
  if (audio) audio.playbackRate = speed;
  useVoicePlayback.setState({ speed });
}

export function stopVoice(conversationId: string) {
  if (conversation !== conversationId) return;
  ++generation;
  conversation = null;
  if (audio) {
    audio.pause();
    audio.removeAttribute('src');
    audio.load();
  }
  useVoicePlayback.setState(idle);
}
