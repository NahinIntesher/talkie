'use client';

import { useSyncExternalStore, type CSSProperties } from 'react';
import { Check } from 'lucide-react';
import { useI18n } from '@/lib/i18n';

const presets = {
  gold: { en: 'Talkie Gold', bn: 'টকি গোল্ড', paper: ['#eceef6', '#0a1217'], bubble: ['#fbbf24', '#4d3a12'], ink: ['#2a1700', '#fdf2d8'] },
  sage: { en: 'Soft Sage', bn: 'সেইজ', paper: ['#e5ece2', '#14221e'], bubble: ['#c5edbd', '#225341'], ink: ['#163526', '#e9fff1'] },
  sand: { en: 'Warm Sand', bn: 'বালুকাবেলা', paper: ['#f2e9de', '#261f1b'], bubble: ['#efdbb4', '#5a412d'], ink: ['#3e2b1d', '#fff0de'] },
  ocean: { en: 'Blue Hour', bn: 'নীল সন্ধ্যা', paper: ['#e3edf9', '#122032'], bubble: ['#c5dafa', '#244771'], ink: ['#172b4d', '#e7f2ff'] },
  rose: { en: 'Rose Dusk', bn: 'গোলাপি গোধূলি', paper: ['#faeaf0', '#2a1b26'], bubble: ['#f2c9da', '#663751'], ink: ['#4e1e36', '#ffecf5'] },
  press: { en: 'Paper Press', bn: 'পেপার প্রেস', paper: ['#f6ead8', '#211a18'], bubble: ['#81451f', '#985328'], ink: ['#fff8ef', '#fff8ef'], doodle: true },
  river: { en: 'River Walk', bn: 'নদীর পথে', paper: ['#e5eee9', '#142320'], bubble: ['#215b52', '#2b6356'], ink: ['#f0fffa', '#f0fffa'], doodle: true },
  orchard: { en: 'Berry Orchard', bn: 'বেরির বাগান', paper: ['#f5e6ea', '#281c26'], bubble: ['#843a60', '#8a3c64'], ink: ['#fff4fa', '#fff4fa'], doodle: true },
  orbit: { en: 'Night Orbit', bn: 'রাতের কক্ষপথ', paper: ['#e7e8f5', '#1c1d2c'], bubble: ['#494778', '#514b87'], ink: ['#f9f5ff', '#f9f5ff'], doodle: true },
};
type Preset = keyof typeof presets;
const presetKeys = Object.keys(presets) as Preset[];
const standardPresets = presetKeys.filter((preset) => !('doodle' in presets[preset]));
const doodlePresets = presetKeys.filter((preset) => 'doodle' in presets[preset]);
const themeEvent = 'talkie-chat-theme';
const keyFor = (user: string, conversation?: string) => `talkie.chatTheme:${user}:${conversation ?? ''}`;

function savedTheme(user?: string, conversation?: string): Preset | null {
  if (!user) return null;
  try {
    const value = localStorage.getItem(keyFor(user, conversation));
    return value && Object.hasOwn(presets, value) ? value as Preset : null;
  } catch {
    return null;
  }
}

function watchTheme(update: () => void) {
  window.addEventListener(themeEvent, update);
  window.addEventListener('storage', update);
  return () => {
    window.removeEventListener(themeEvent, update);
    window.removeEventListener('storage', update);
  };
}

export function useChatTheme(user?: string, conversation?: string) {
  const selected = useSyncExternalStore(watchTheme, () => savedTheme(user, conversation), () => null);
  const fallback = useSyncExternalStore(watchTheme, () => savedTheme(user), () => null);
  return { selected, preset: selected ?? fallback ?? 'gold' };
}

export function chatThemeStyle(preset: Preset, preview = false): CSSProperties | undefined {
  if (preset === 'gold' && !preview) return undefined;
  const theme = presets[preset];
  const { paper, bubble, ink } = theme;
  return {
    '--wallpaper': `light-dark(${paper.join(', ')})`,
    '--bubble-out': `light-dark(${bubble.join(', ')})`,
    '--bubble-out-text': `light-dark(${ink.join(', ')})`,
    '--chat-doodle': 'doodle' in theme ? `url('/chat-wallpapers/${preset}.png')` : 'initial',
    '--chat-doodle-size': 'doodle' in theme ? (preview ? '57.6px 54.4px' : '115.2px 108.8px') : '26px 26px',
  } as CSSProperties;
}

export function ChatThemePicker({ user, conversation, onSelect }: { user: string; conversation?: string; onSelect?: () => void }) {
  const { locale } = useI18n();
  const { selected, preset } = useChatTheme(user, conversation);
  function choose(value: Preset | null) {
    const key = keyFor(user, conversation);
    if (value) localStorage.setItem(key, value);
    else localStorage.removeItem(key);
    window.dispatchEvent(new Event(themeEvent));
    onSelect?.();
  }

  return (
    <div className="space-y-3">
      {conversation && (
        <button type="button" aria-pressed={selected === null} onClick={() => choose(null)} className="flex w-full items-center justify-between rounded-xl border border-border px-3 py-2.5 text-left font-semibold hover:bg-surface-2">
          {locale === 'bn' ? 'ডিফল্ট থিম ব্যবহার করুন' : 'Use default theme'}
          {selected === null && <Check className="size-4 text-brand" aria-hidden />}
        </button>
      )}
      {[standardPresets, doodlePresets].map((group) => (
        <div key={group[0]}>
          {group === doodlePresets && <h3 className="mb-2 text-sm font-semibold text-muted">{locale === 'bn' ? 'ডুডল' : 'Doodle'}</h3>}
          <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
            {group.map((value) => {
              const active = (conversation ? selected : preset) === value;
              return (
                <button key={value} type="button" aria-pressed={active} onClick={() => choose(value)} className="min-w-0 rounded-xl border border-border p-2 text-left hover:bg-surface-2 aria-pressed:border-brand">
                  <span className="chat-wallpaper flex h-14 flex-col justify-between gap-2 overflow-hidden rounded-lg p-2.5" style={chatThemeStyle(value, true)} aria-hidden>
                    <span className="chat-bubble-in h-2.5 w-2/5 rounded-full bg-[var(--message-fill)]" />
                    <span className="h-2.5 w-3/5 self-end rounded-full bg-[var(--bubble-out)] shadow-sm" />
                  </span>
                  <span className="mt-2 flex items-center justify-between gap-1 text-sm font-semibold">{presets[value][locale]}{active && <Check className="size-4 shrink-0 text-brand" aria-hidden />}</span>
                </button>
              );
            })}
          </div>
        </div>
      ))}
    </div>
  );
}
