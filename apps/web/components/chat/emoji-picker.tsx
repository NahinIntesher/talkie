'use client';

import { useMemo, useState } from 'react';
import clsx from 'clsx';
import { Car, Clock, Dog, Flag, Heart, Lightbulb, Pizza, Smile, Volleyball, type LucideIcon } from 'lucide-react';
import { EMOJI_GROUPS } from './emoji-data';

const RECENT_KEY = 'talkie.emoji.recent';
const ICONS: Record<string, LucideIcon> = {
  smileys: Smile,
  animals: Dog,
  food: Pizza,
  activity: Volleyball,
  travel: Car,
  objects: Lightbulb,
  symbols: Heart,
  flags: Flag,
};

function readRecent(): string[] {
  try {
    const list = JSON.parse(localStorage.getItem(RECENT_KEY) ?? '[]');
    return Array.isArray(list) ? list.filter((item): item is string => typeof item === 'string').slice(0, 32) : [];
  } catch {
    return [];
  }
}

/** The composer's emoji picker: recent picks first, then the keyboard's sections, flags included. */
export function EmojiPicker({ onPick, className }: { onPick: (emoji: string) => void; className?: string }) {
  const [recent, setRecent] = useState<string[]>(readRecent);
  const [tab, setTab] = useState(() => (readRecent().length ? 'recent' : 'smileys'));
  const tabs = useMemo(() => [{ key: 'recent', Icon: Clock }, ...EMOJI_GROUPS.map((group) => ({ key: group.key, Icon: ICONS[group.key] ?? Smile }))], []);
  const list = tab === 'recent' ? recent : (EMOJI_GROUPS.find((group) => group.key === tab)?.list ?? []);

  const pick = (emoji: string) => {
    onPick(emoji);
    const next = [emoji, ...recent.filter((item) => item !== emoji)].slice(0, 32);
    try {
      localStorage.setItem(RECENT_KEY, JSON.stringify(next));
    } catch {}
    // The recent tab keeps its order while it is open so the grid does not jump under the pointer.
    if (tab !== 'recent') setRecent(next);
  };

  return (
    <div className={clsx('flex flex-col', className)}>
      <div role="tablist" className="flex items-center gap-0.5 border-b border-border px-1 pb-2">
        {tabs.map(({ key, Icon }) => (
          <button
            key={key}
            role="tab"
            aria-selected={tab === key}
            aria-label={key}
            onClick={() => setTab(key)}
            className={clsx(
              'inline-flex size-9 flex-1 items-center justify-center rounded-xl transition-colors',
              tab === key ? 'bg-brand-soft text-brand' : 'text-subtle hover:bg-surface-2 hover:text-text',
            )}
          >
            <Icon className="size-[1.1rem]" aria-hidden />
          </button>
        ))}
      </div>
      <div className="h-64 overflow-y-auto pt-2">
        {list.length ? (
          <div className="grid grid-cols-8 gap-1">
            {list.map((char) => (
              <button
                key={char}
                onClick={() => pick(char)}
                className="inline-flex size-10 items-center justify-center rounded-xl text-2xl transition-transform hover:scale-110 hover:bg-surface-2"
              >
                {char}
              </button>
            ))}
          </div>
        ) : (
          <div className="flex h-full items-center justify-center text-subtle">
            <Clock className="size-9" aria-hidden />
          </div>
        )}
      </div>
    </div>
  );
}
