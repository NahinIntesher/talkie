'use client';

import { useEffect, useState, type ComponentType, type ReactNode } from 'react';
import clsx from 'clsx';

export type EmptyKind = 'search' | 'chat' | 'people' | 'media' | 'calls' | 'meet' | 'link' | 'bell';

type LottieProps = { src: string | object; loop?: boolean; autoplay?: boolean; className?: string };
let player: Promise<ComponentType<LottieProps>> | null = null;
const files = new Map<EmptyKind, Promise<unknown>>();

/** What a screen shows when there is nothing in it: a soft looping animation, a title, and maybe a line and an action. */
export function EmptyState({ kind, title, subtitle, action, compact, className }: {
  kind: EmptyKind;
  title: string;
  subtitle?: ReactNode;
  action?: ReactNode;
  compact?: boolean;
  className?: string;
}) {
  const [Lottie, setLottie] = useState<ComponentType<LottieProps> | null>(null);
  const [data, setData] = useState<unknown>(null);
  useEffect(() => {
    let live = true;
    if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return;
    player ??= import('lottie-react').then((module) => module.LottieLight as unknown as ComponentType<LottieProps>);
    if (!files.has(kind)) files.set(kind, fetch(`/lottie/${kind}.json`).then((response) => response.json()));
    void Promise.all([player, files.get(kind)]).then(([component, json]) => {
      if (!live) return;
      setLottie(() => component);
      setData(json);
    }).catch(() => {});
    return () => { live = false; };
  }, [kind]);
  const size = compact ? 'size-28' : 'size-40';
  return (
    <div className={clsx('flex flex-col items-center justify-center px-6 py-8 text-center', className)}>
      <div className={clsx(size, 'shrink-0')} aria-hidden>
        {Lottie && data ? <Lottie src={data as object} loop autoplay className="size-full" /> : <span className="block size-full scale-75 rounded-full bg-brand/10" />}
      </div>
      <p className={clsx('mt-2 font-extrabold text-text', compact ? 'text-[0.95rem]' : 'text-lg')}>{title}</p>
      {subtitle && <p className="mt-1.5 max-w-xs text-sm leading-relaxed text-muted">{subtitle}</p>}
      {action && <div className="mt-5">{action}</div>}
    </div>
  );
}
