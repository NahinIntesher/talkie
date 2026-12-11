import type { Metadata } from 'next';
import { readSocialVideo } from '@talkie/contracts';
import { SocialVideoPlayer } from '@/components/chat/social-video-player';

export const metadata: Metadata = { title: 'Video player', robots: { index: false, follow: false } };

/** The mobile app opens this standalone page after the user chooses to play a shared video. */
export default async function VideoPlayerPage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const { kind, id, lang } = await searchParams;
  const locale = lang === 'bn' ? 'bn' : 'en';
  const video = readSocialVideo({ kind, id });
  return <main className="h-dvh w-full bg-[#080a0e] text-white">
    {video ? <SocialVideoPlayer video={video} title={video.kind === 'tiktok' ? 'TikTok video' : 'Facebook video'} locale={locale} />
      : <div className="grid size-full place-items-center p-5 text-center">{locale === 'bn' ? 'ভিডিওটি খোলা যায়নি।' : 'This video couldn’t be opened.'}</div>}
  </main>;
}
