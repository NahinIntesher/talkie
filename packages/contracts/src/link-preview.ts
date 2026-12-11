export interface LinkPreview {
  url: string;
  title: string;
  description?: string;
  thumbnail?: string;
  video?: boolean;
  socialVideo?: SocialVideo;
}

export type SocialVideo = { kind: 'tiktok' | 'facebook-reel' | 'facebook-video'; id: string };

const videoId = /^\d{5,25}$/;

function socialSource(raw: string) {
  try {
    const url = new URL(raw);
    if (url.protocol !== 'https:' || url.username || url.password || url.port) return;
    if (['tiktok.com', 'www.tiktok.com', 'm.tiktok.com', 'vm.tiktok.com', 'vt.tiktok.com'].includes(url.hostname)) return { url, provider: 'tiktok' as const };
    if (['facebook.com', 'www.facebook.com', 'm.facebook.com', 'web.facebook.com', 'fb.watch'].includes(url.hostname)) return { url, provider: 'facebook' as const };
  } catch { /* A malformed URL is never a playable source. */ }
}

export function socialVideoFromUrl(raw: string): SocialVideo | undefined {
  const source = socialSource(raw);
  if (!source) return;
  const { url, provider } = source;
  if (provider === 'tiktok') {
    const id = /^\/@[^/]+\/video\/(\d+)\/?$/.exec(url.pathname)?.[1];
    return id && videoId.test(id) ? { kind: 'tiktok', id } : undefined;
  }
  const reel = /^\/reels?\/(\d+)\/?$/.exec(url.pathname)?.[1];
  if (reel && videoId.test(reel)) return { kind: 'facebook-reel', id: reel };
  const id = /^(?:\/watch\/?|\/video\.php)$/.test(url.pathname) ? url.searchParams.get('v')
    : /^\/(?:[^/]+\/)?videos\/(?:[^/]+\/)?(\d+)\/?$/.exec(url.pathname)?.[1];
  return id && videoId.test(id) ? { kind: 'facebook-video', id } : undefined;
}

export function readSocialVideo(value: unknown): SocialVideo | undefined {
  if (!value || typeof value !== 'object' || !('kind' in value) || !('id' in value) ||
      typeof value.id !== 'string' || !videoId.test(value.id)) return;
  if (value.kind === 'tiktok' || value.kind === 'facebook-reel' || value.kind === 'facebook-video') return { kind: value.kind, id: value.id };
}

export function socialVideoForPreview(raw: string, value: unknown) {
  const direct = socialVideoFromUrl(raw);
  if (direct) return direct;
  const source = socialSource(raw);
  const video = readSocialVideo(value);
  if (!source || !video) return;
  const { url, provider } = source;
  if (provider === 'tiktok' && video.kind === 'tiktok' &&
      (['vm.tiktok.com', 'vt.tiktok.com'].includes(url.hostname) || /^\/t\//.test(url.pathname))) return video;
  if (provider === 'facebook' && video.kind !== 'tiktok' &&
      (url.hostname === 'fb.watch' || /^\/share\/[prv]\//.test(url.pathname))) return video;
}

export function socialPlayerUrl(video: SocialVideo) {
  if (video.kind === 'tiktok') return `https://www.tiktok.com/player/v1/${video.id}?autoplay=0&rel=0`;
  const href = video.kind === 'facebook-reel' ? `https://www.facebook.com/reel/${video.id}/` : `https://www.facebook.com/watch/?v=${video.id}`;
  return `https://www.facebook.com/plugins/video.php?${new URLSearchParams({ href, show_text: 'false', autoplay: 'false' })}`;
}

export function localSocialPreview(url: string): LinkPreview | undefined {
  const socialVideo = socialVideoFromUrl(url);
  if (socialVideo) return { url, title: socialVideo.kind === 'tiktok' ? 'TikTok video' : socialVideo.kind === 'facebook-reel' ? 'Facebook Reel' : 'Facebook video', video: true, socialVideo };
}

export function previewUrl(text: string): string | undefined {
  for (const match of text.matchAll(/https?:\/\/[^\s<>"']+/gi)) {
    let candidate = match[0].replace(/[.,!?;:]+$/, '');
    for (const [open, close] of [['(', ')'], ['[', ']']] as const) {
      const count = (char: string) => candidate.split(char).length - 1;
      while (candidate.endsWith(close) && count(close) > count(open)) candidate = candidate.slice(0, -1);
    }
    if (candidate.length > 2048) continue;
    try {
      const url = new URL(candidate);
      if (url.hostname.includes('.') && !url.username && !url.password) return candidate;
    } catch { /* Keep looking for the first valid link. */ }
  }
}

/** Accept only the inline raster formats that the preview service creates. */
export function previewThumbnail(value: unknown): string | undefined {
  if (typeof value === 'string' && value.length <= 66_000 && /^data:image\/(?:jpeg|png|webp);base64,[A-Za-z0-9+/]+={0,2}$/.test(value)) return value;
}

export function readLinkPreview(value: unknown, text: string): LinkPreview | undefined {
  if (!value || typeof value !== 'object' || !('url' in value) || !('title' in value) ||
      typeof value.url !== 'string' || value.url !== previewUrl(text) ||
      typeof value.title !== 'string' || !value.title.trim()) return;
  const socialVideo = socialVideoForPreview(value.url, 'socialVideo' in value ? value.socialVideo : undefined);
  return {
    url: value.url,
    title: value.title.slice(0, 240),
    description: 'description' in value && typeof value.description === 'string' ? value.description.slice(0, 500) : undefined,
    thumbnail: 'thumbnail' in value ? previewThumbnail(value.thumbnail) : undefined,
    video: !!socialVideo || ('video' in value && value.video === true),
    ...(socialVideo ? { socialVideo } : {}),
  };
}
