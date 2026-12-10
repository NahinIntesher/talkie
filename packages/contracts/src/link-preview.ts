export interface LinkPreview {
  url: string;
  title: string;
  description?: string;
  thumbnail?: string;
  video?: boolean;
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
  return {
    url: value.url,
    title: value.title.slice(0, 240),
    description: 'description' in value && typeof value.description === 'string' ? value.description.slice(0, 500) : undefined,
    thumbnail: 'thumbnail' in value ? previewThumbnail(value.thumbnail) : undefined,
    video: 'video' in value && value.video === true,
  };
}
