'use client';

import { useEffect, useRef, useState } from 'react';
import { Loader2, RotateCw } from 'lucide-react';
import { socialPlayerUrl, type SocialVideo } from '@talkie/contracts';

export function SocialVideoPlayer({ video, title, locale }: { video: SocialVideo; title: string; locale: 'bn' | 'en' }) {
  const frame = useRef<HTMLIFrameElement>(null);
  const [status, setStatus] = useState<'loading' | 'ready' | 'failed'>('loading');
  const [attempt, setAttempt] = useState(0);
  const source = socialPlayerUrl(video);
  const provider = video.kind === 'tiktok' ? 'TikTok' : 'Facebook';
  useEffect(() => {
    const timer = setTimeout(() => setStatus((status) => status === 'loading' ? 'failed' : status), 15_000);
    const onMessage = (event: MessageEvent) => {
      if (event.origin !== 'https://www.tiktok.com' || event.source !== frame.current?.contentWindow || video.kind !== 'tiktok') return;
      if (event.data?.['x-tiktok-player'] === true && event.data.type === 'onPlayerError') setStatus('failed');
    };
    window.addEventListener('message', onMessage);
    return () => { clearTimeout(timer); window.removeEventListener('message', onMessage); };
  }, [video.kind, attempt]);
  return (
    <div className="relative grid h-full min-h-0 w-full place-items-center overflow-hidden bg-[#080a0e] text-white">
      {status !== 'failed' && <iframe ref={frame} key={attempt} src={source} title={title}
        className="absolute inset-0 size-full border-0" referrerPolicy="origin"
        sandbox="allow-scripts allow-same-origin allow-presentation" allow="fullscreen; encrypted-media; picture-in-picture" allowFullScreen
        onLoad={() => setStatus((status) => status === 'loading' ? 'ready' : status)} onError={() => setStatus('failed')} />}
      {status === 'loading' && <Loader2 className="pointer-events-none relative size-7 animate-spin text-white/70" role="status"
        aria-label={locale === 'bn' ? 'ভিডিও লোড হচ্ছে' : 'Loading video'} />}
      {status === 'failed' && <div className="space-y-4 px-5 text-center">
        <p className="text-sm">{locale === 'bn' ? `${provider} এই ভিডিওটি চালাতে পারছে না।` : `${provider} couldn’t play this video.`}</p>
        <button type="button" onClick={() => { setStatus('loading'); setAttempt((value) => value + 1); }}
          className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-white/15 px-4 text-sm hover:bg-white/20">
          <RotateCw className="size-4" />{locale === 'bn' ? 'আবার চেষ্টা করুন' : 'Try again'}
        </button>
      </div>}
    </div>
  );
}
