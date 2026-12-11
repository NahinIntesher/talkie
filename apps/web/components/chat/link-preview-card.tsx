'use client';

import { useCallback, useState } from 'react';
import clsx from 'clsx';
import { ExternalLink, Link2, Play } from 'lucide-react';
import { socialVideoInfo, type LinkPreview } from '@talkie/contracts';
import { Dialog } from '@/components/ui/overlay';
import { useI18n } from '@/lib/i18n';
import { SocialVideoPlayer } from './social-video-player';

export function LinkPreviewCard({ preview, mine }: { preview: LinkPreview; mine: boolean }) {
  const { locale } = useI18n();
  const [playing, setPlaying] = useState(false);
  const close = useCallback(() => setPlaying(false), []);
  const video = preview.socialVideo;
  const info = video && socialVideoInfo(video);
  const provider = info?.provider;
  const domain = new URL(preview.url).hostname.replace(/^www\./, '');
  const [broken, setBroken] = useState(false);
  const showImage = !!preview.thumbnail && !broken;
  const card = clsx('group/link block w-full min-w-0 overflow-hidden rounded-[0.92rem] text-left focus-visible:outline-2 focus-visible:-outline-offset-2',
    mine ? 'bg-[color-mix(in_srgb,var(--bubble-out-text)_5%,transparent)]' : 'bg-surface-2/65');
  const body = <>
    {(showImage || video) && <span className={clsx('relative block w-full overflow-hidden bg-[#171b21] text-white', showImage ? 'aspect-[1.91]' : 'aspect-[2.7] bg-[radial-gradient(ellipse_at_center,#403327,#191c24_70%)]')}>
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
      <span className="mt-1 flex min-w-0 items-center gap-1.5 text-xs font-medium">
        {video ? <Play className="size-3.5 shrink-0" aria-hidden /> : <Link2 className="size-3.5 shrink-0" aria-hidden />}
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
    {playing && <Dialog open onClose={close} title={provider ?? ''} className="sm:max-w-[50rem]!">
      <div className="flex min-h-0 flex-col gap-3 overflow-y-auto px-3 pb-4 sm:px-5">
        <div className={clsx('mx-auto w-full shrink-0 overflow-hidden rounded-2xl bg-[#080a0e]',
          info?.vertical ? 'h-[min(65dvh,42rem)] min-h-[200px] max-w-[26rem]' : 'aspect-video min-h-[200px] max-h-[63dvh]')}>
          <SocialVideoPlayer video={video} title={preview.title} locale={locale} />
        </div>
        <div className="flex flex-wrap items-center justify-between gap-1 rounded-xl bg-surface-2 px-3 py-1">
          <p className="min-w-0 flex-1 line-clamp-2 text-sm font-medium wrap-anywhere">{preview.title}</p>
          <a href={preview.url} target="_blank" rel="noopener noreferrer nofollow"
          className="inline-flex min-h-10 items-center gap-2 rounded-lg px-2 text-sm font-medium text-brand hover:bg-surface-3">
          <ExternalLink className="size-4" aria-hidden />{locale === 'bn' ? `${provider}-এ খুলুন` : `Open on ${provider}`}
          </a>
        </div>
      </div>
    </Dialog>}
  </>;
}
