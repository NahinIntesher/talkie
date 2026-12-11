export interface LinkPreview {
  url: string;
  title: string;
  description?: string;
  thumbnail?: string;
  video?: boolean;
  socialVideo?: SocialVideo;
}

const socialKinds = {
  tiktok: { provider: 'TikTok', title: 'TikTok video', vertical: true, id: /^\d{5,25}$/ },
  'facebook-reel': { provider: 'Facebook', title: 'Facebook Reel', vertical: true, id: /^\d{5,25}$/ },
  'facebook-video': { provider: 'Facebook', title: 'Facebook video', vertical: false, id: /^\d{5,25}$/ },
  youtube: { provider: 'YouTube', title: 'YouTube video', vertical: false, id: /^[\w-]{11}$/ },
  'youtube-shorts': { provider: 'YouTube', title: 'YouTube Short', vertical: true, id: /^[\w-]{11}$/ },
  'instagram-reel': { provider: 'Instagram', title: 'Instagram Reel', vertical: true, id: /^[\w-]{5,24}$/ },
  vimeo: { provider: 'Vimeo', title: 'Vimeo video', vertical: false, id: /^\d{5,15}$/ },
} as const;

export type SocialVideo = { kind: keyof typeof socialKinds; id: string };

export function socialVideoInfo(video: SocialVideo) {
  return socialKinds[video.kind];
}

const videoId = /^\d{5,25}$/;

function socialSource(raw: string) {
  try {
    const url = new URL(raw);
    if (url.protocol !== 'https:' || url.username || url.password || url.port) return;
    if (['tiktok.com', 'www.tiktok.com', 'm.tiktok.com', 'vm.tiktok.com', 'vt.tiktok.com'].includes(url.hostname)) return { url, provider: 'tiktok' as const };
    if (['facebook.com', 'www.facebook.com', 'm.facebook.com', 'web.facebook.com', 'fb.watch'].includes(url.hostname)) return { url, provider: 'facebook' as const };
    if (['youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be'].includes(url.hostname)) return { url, provider: 'youtube' as const };
    if (['instagram.com', 'www.instagram.com', 'm.instagram.com'].includes(url.hostname)) return { url, provider: 'instagram' as const };
    if (['vimeo.com', 'www.vimeo.com', 'player.vimeo.com'].includes(url.hostname)) return { url, provider: 'vimeo' as const };
  } catch { /* A malformed URL is never a playable source. */ }
}

export function socialVideoFromUrl(raw: string): SocialVideo | undefined {
  const source = socialSource(raw);
  if (!source) return;
  const { url, provider } = source;
  if (provider === 'youtube') {
    const shorts = /^\/shorts\/([\w-]+)\/?$/.exec(url.pathname)?.[1];
    const id = url.hostname === 'youtu.be' ? /^\/([\w-]+)\/?$/.exec(url.pathname)?.[1]
      : /^\/watch\/?$/.test(url.pathname) ? url.searchParams.get('v') : shorts ?? /^\/(?:live|embed)\/([\w-]+)\/?$/.exec(url.pathname)?.[1];
    return readSocialVideo({ kind: shorts && url.hostname !== 'youtu.be' ? 'youtube-shorts' : 'youtube', id });
  }
  if (provider === 'instagram') return readSocialVideo({
    kind: 'instagram-reel', id: /^\/(?:reel|reels|tv)\/([\w-]+)\/?$/.exec(url.pathname)?.[1],
  });
  if (provider === 'vimeo') return readSocialVideo({
    kind: 'vimeo', id: (url.hostname === 'player.vimeo.com' ? /^\/video\/(\d+)\/?$/ : /^\/(\d+)\/?$/).exec(url.pathname)?.[1],
  });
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
      typeof value.kind !== 'string' || typeof value.id !== 'string' || !Object.hasOwn(socialKinds, value.kind)) return;
  const kind = value.kind as SocialVideo['kind'];
  if (socialKinds[kind].id.test(value.id)) return { kind, id: value.id };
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
  if (provider === 'facebook' && (video.kind === 'facebook-reel' || video.kind === 'facebook-video') &&
      (url.hostname === 'fb.watch' || /^\/share\/[prv]\//.test(url.pathname))) return video;
  if (provider === 'instagram' && video.kind === 'instagram-reel' && /^\/share\/(?:reel\/)?[\w-]+\/?$/.test(url.pathname)) return video;
}

export function socialPlayerUrl(video: SocialVideo) {
  if (video.kind === 'tiktok') return `https://www.tiktok.com/player/v1/${video.id}?autoplay=0&rel=0`;
  if (video.kind === 'youtube' || video.kind === 'youtube-shorts') return `https://www.youtube-nocookie.com/embed/${video.id}?playsinline=1&rel=0`;
  if (video.kind === 'instagram-reel') return `https://www.instagram.com/reel/${video.id}/embed/`;
  if (video.kind === 'vimeo') return `https://player.vimeo.com/video/${video.id}?dnt=1`;
  const href = video.kind === 'facebook-reel' ? `https://www.facebook.com/reel/${video.id}/` : `https://www.facebook.com/watch/?v=${video.id}`;
  return `https://www.facebook.com/plugins/video.php?${new URLSearchParams({ href, show_text: 'false', autoplay: 'false' })}`;
}

export function localSocialPreview(url: string): LinkPreview | undefined {
  const socialVideo = socialVideoFromUrl(url);
  if (socialVideo) return { url, title: socialVideoInfo(socialVideo).title, video: true, socialVideo };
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
