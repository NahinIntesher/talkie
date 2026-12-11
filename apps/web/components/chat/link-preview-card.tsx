'use client';

import { useCallback, useState } from 'react';
import clsx from 'clsx';
import { ExternalLink, Link2, Play } from 'lucide-react';
import type { LinkPreview } from '@talkie/contracts';
import { Dialog } from '@/components/ui/overlay';
import { useI18n } from '@/lib/i18n';
import { SocialVideoPlayer } from './social-video-player';

export function LinkPreviewCard({ preview, mine }: { preview: LinkPreview; mine: boolean }) {
  const { locale } = useI18n();
  const [playing, setPlaying] = useState(false);
  const close = useCallback(() => setPlaying(false), []);
  const video = preview.socialVideo;
  const provider = video?.kind === 'tiktok' ? 'TikTok' : 'Facebook';
  const domain = new URL(preview.url).hostname.replace(/^www\./, '');
  const [broken, setBroken] = useState(false);
  const showImage = !!preview.thumbnail && !broken;
  const card = clsx('group/link block w-[21rem] max-w-full overflow-hidden rounded-[0.92rem] text-left focus-visible:outline-2 focus-visible:-outline-offset-2',
    mine ? 'bg-[color-mix(in_srgb,var(--bubble-out-text)_5%,transparent)]' : 'bg-surface-2/65');
  const body = <>
    {(showImage || video) && <span className="relative block aspect-[1.91] w-full overflow-hidden bg-[#171b21] text-white">
      {showImage && <img src={preview.thumbnail} onError={() => setBroken(true)} alt="" loading="lazy" decoding="async" className="absolute inset-0 size-full object-cover" />}
      {(preview.video || video) && <span className="absolute inset-0 grid place-items-center bg-black/15">
        <span className="grid size-11 place-items-center rounded-full bg-black/65 shadow-sm backdrop-blur-sm transition-transform group-hover/link:scale-105">
          <Play className="translate-x-px size-5 fill-current" aria-hidden />
        </span>
      </span>}
    </span>}
    <span className="flex min-w-0 flex-col gap-1 px-3 py-2.5">
      <span className="line-clamp-2 text-sm leading-snug font-semibold wrap-anywhere">{preview.title}</span>
      {preview.description && <span className={clsx('line-clamp-2 text-xs leading-snug wrap-anywhere', mine ? 'text-[var(--bubble-out-meta)]' : 'text-muted')}>{preview.description}</span>}
      <span className="mt-0.5 flex min-w-0 items-center gap-1.5 text-xs">
        <Link2 className="size-3.5 shrink-0" aria-hidden />
        <span className="truncate" dir="ltr">{video ? provider : domain}</span>
        {!video && <ExternalLink className="ml-auto size-3 shrink-0 opacity-70" aria-hidden />}
      </span>
    </span>
  </>;
  if (!video) return <a href={preview.url} target="_blank" rel="noopener noreferrer nofollow" className={card}>{body}</a>;
  return <>
    <button className={card} type="button" onClick={() => setPlaying(true)} aria-haspopup="dialog" aria-label={
      locale === 'bn' ? `ভিডিও চালান · ${preview.title}` : `Play video · ${preview.title}`}>
      {body}
    </button>
    {playing && <Dialog open onClose={close} title={provider} wide>
      <div className="flex min-h-0 flex-col gap-3 px-4 pb-4 sm:px-5">
        <div className={clsx('mx-auto w-full overflow-hidden rounded-2xl', video.kind === 'facebook-video' ? 'aspect-video' : 'h-[min(64dvh,560px)] max-w-[21rem]')}>
          <SocialVideoPlayer video={video} title={preview.title} locale={locale} />
        </div>
        <a href={preview.url} target="_blank" rel="noopener noreferrer nofollow"
          className="inline-flex min-h-10 items-center justify-center gap-2 self-center rounded-lg px-3 text-sm font-medium text-brand hover:bg-surface-2">
          <ExternalLink className="size-4" aria-hidden />{locale === 'bn' ? `${provider}-এ খুলুন` : `Open on ${provider}`}
        </a>
      </div>
    </Dialog>}
  </>;
}
