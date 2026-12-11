import { Resolver } from 'node:dns/promises';
import { request as http } from 'node:http';
import { request as https } from 'node:https';
import { ipToBuffer } from '@talkie/core';
import { localSocialPreview, socialVideoForPreview, socialVideoFromUrl, type LinkPreview } from '@talkie/contracts';
import type { FastifyInstance } from 'fastify';
import sharp from 'sharp';
import { z } from 'zod';
import type { Context } from './context.ts';

const raster = new Set(['image/jpeg', 'image/png', 'image/webp']);
const html = new Set(['text/html', 'application/xhtml+xml']);
const resolver = new Resolver({ timeout: 800, tries: 1 });
const thumbnailLimit = 48 * 1024;
const imageLimit = 4 * 1024 * 1024;
const imageTypes = new Set([...raster, 'application/octet-stream']);

export function publicAddress(address: string): boolean {
  const ip = ipToBuffer(address);
  if (ip?.length === 4) {
    const [a, b, c] = ip;
    return a !== 0 && a !== 10 && a !== 127 && a! < 224 &&
      !(a === 100 && b! >= 64 && b! <= 127) &&
      !(a === 169 && b === 254) && !(a === 172 && b! >= 16 && b! <= 31) &&
      !(a === 192 && (b === 168 || (b === 0 && (c === 0 || c === 2)) || (b === 88 && c === 99))) &&
      !(a === 198 && (b === 18 || b === 19 || (b === 51 && c === 100))) &&
      !(a === 203 && b === 0 && c === 113);
  }
  if (ip?.length !== 16) return false;
  // Global unicast only, excluding special-purpose, transition and documentation ranges.
  return (ip[0]! & 0xe0) === 0x20 &&
    !(ip[0] === 0x20 && (ip[1] === 2 || (ip[1] === 1 && (ip[2]! < 2 || (ip[2] === 0x0d && ip[3] === 0xb8))))) &&
    !(ip[0] === 0x3f && (ip[1]! & 0xf0) === 0xf0);
}

async function addressOf(url: URL) {
  const host = url.hostname.replace(/^\[|\]$/g, '');
  if (!host.includes('.') || ipToBuffer(host) || !['http:', 'https:'].includes(url.protocol) ||
      url.username || url.password || url.port || /\.(?:localhost|local|internal|lan|home|test|invalid|example|onion)\.?$/i.test(host)) {
    throw new Error('Unsupported preview destination');
  }
  const [ipv4, ipv6] = await Promise.allSettled([resolver.resolve4(host), resolver.resolve6(host)]);
  const addresses = [
    ...(ipv4.status === 'fulfilled' ? ipv4.value.map((address) => ({ address, family: 4 as const })) : []),
    ...(ipv6.status === 'fulfilled' ? ipv6.value.map((address) => ({ address, family: 6 as const })) : []),
  ];
  if (!addresses.length || addresses.some(({ address }) => !publicAddress(address))) throw new Error('Unsupported preview address');
  return addresses[0]!;
}

async function readPublic(url: URL, types: ReadonlySet<string>, limit: number, signal: AbortSignal, redirects = 0,
  onDestination?: (url: URL) => void): Promise<{ url: URL; type: string; bytes: Buffer } | null> {
  const { address, family } = await addressOf(url);
  onDestination?.(url);
  const response = await new Promise<import('node:http').IncomingMessage>((resolve, reject) => {
    const request = url.protocol === 'https:' ? https : http;
    const operation = request(url, {
      agent: false, signal, family,
      // Keep the original HTTPS host for certificate verification and pin the vetted IP for this connection.
      lookup: (_host, _opts, done) => done(null, address, family),
      headers: { 'user-agent': 'TalkieLinkPreview/1.0', accept: [...types].join(', '), 'accept-encoding': 'identity' },
    }, resolve);
    operation.once('error', reject);
    operation.end();
  });
  try {
    const status = response.statusCode ?? 0;
    if ([301, 302, 303, 307, 308].includes(status) && response.headers.location && redirects < 3) {
      response.destroy();
      return await readPublic(new URL(response.headers.location, url), types, limit, signal, redirects + 1, onDestination);
    }
    const type = (response.headers['content-type'] ?? '').split(';')[0]!.trim().toLowerCase();
    const page = html.has(type);
    if (status !== 200 || !types.has(type) || (!page && Number(response.headers['content-length']) > limit)) return null;
    const chunks: Buffer[] = [];
    let count = 0;
    let ending = '';
    for await (const chunk of response as AsyncIterable<Buffer>) {
      if (!page && count + chunk.length > limit) return null;
      const part = chunk.subarray(0, limit - count);
      chunks.push(part);
      count += part.length;
      if (page) {
        const sample = ending + part.toString('latin1');
        if (/<\/head\s*>|<body\b/i.test(sample) || count === limit) break;
        ending = sample.slice(-20);
      }
    }
    return { url, type, bytes: Buffer.concat(chunks, count) };
  } finally {
    response.destroy();
  }
}

const names: Record<string, string> = { amp: '&', quot: '"', apos: "'", lt: '<', gt: '>', nbsp: ' ', ndash: '–', mdash: '—', hellip: '…' };
const decodeEntities = (value: string) => value.replace(/&(#x[\da-f]+|#\d+|[a-z]+);/gi, (entity, key: string) => {
  if (key[0] !== '#') return names[key.toLowerCase()] ?? entity;
  const code = key[1]?.toLowerCase() === 'x' ? Number.parseInt(key.slice(2), 16) : Number(key.slice(1));
  return code > 0 && code <= 0x10ffff && (code < 0xd800 || code > 0xdfff) ? String.fromCodePoint(code) : '�';
});
const plain = (value: string | undefined, limit: number) =>
  decodeEntities(value ?? '').replace(/[\x00-\x1f\x7f\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, limit);

export function pageMetadata(document: string) {
  const head = document.split(/<\/head\s*>|<body\b/i, 1)[0] ?? '';
  const fields = new Map<string, string>();
  const cleanHead = head.replace(/<!--[\s\S]*?(?:-->|$)|<(?:script|style)\b[\s\S]*?(?:<\/(?:script|style)>|$)/gi, '');
  for (const tag of cleanHead.matchAll(/<meta(?=\s)(?:"[^"]*"|'[^']*'|[^'">])*>/gi)) {
    const entries = new Map<string, string>();
    for (const match of tag[0].matchAll(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/g)) {
      entries.set(match[1]!.toLowerCase(), match[2] ?? match[3] ?? match[4] ?? '');
    }
    const name = (entries.get('property') ?? entries.get('name'))?.toLowerCase();
    const value = entries.get('content');
    if (name && value && !fields.has(name)) fields.set(name, value);
  }
  return {
    title: plain(fields.get('og:title') ?? fields.get('twitter:title') ?? /<title[^>]*>([^<]+)<\/title>/i.exec(cleanHead)?.[1], 240),
    description: plain(fields.get('og:description') ?? fields.get('twitter:description') ?? fields.get('description'), 500),
    image: decodeEntities(fields.get('og:image:secure_url') ?? fields.get('og:image') ?? fields.get('og:image:url') ??
      fields.get('twitter:image') ?? fields.get('twitter:image:src') ?? '').trim(),
    video: /^video(?:[.:]|$)/i.test(fields.get('og:type') ?? '') || fields.get('twitter:card') === 'player',
    ...(fields.has('og:url') ? { canonical: decodeEntities(fields.get('og:url')!).trim() } : {}),
  };
}

function videoId(url: URL) {
  const host = url.hostname.toLowerCase();
  const value = host === 'youtu.be' ? url.pathname.split('/')[1]
    : /^(?:(?:www|m|music)\.)?youtube\.com$/.test(host)
      ? url.searchParams.get('v') ?? /^\/(?:shorts|live|embed)\/([^/]+)/.exec(url.pathname)?.[1] : undefined;
  return value && /^[\w-]{11}$/.test(value) ? value : undefined;
}

export function rasterType(bytes: Buffer): string | undefined {
  if (bytes.length >= 12 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return 'image/jpeg';
  if (bytes.length >= 24 && bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) return 'image/png';
  if (bytes.length >= 16 && bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
}

/** Store a small raster inside the encrypted message, without a receiver-side request to the original site. */
export async function previewThumbnail(bytes: Buffer, signal?: AbortSignal): Promise<string | undefined> {
  if (bytes.length > imageLimit || !rasterType(bytes)) return;
  for (const size of [480, 320, 200]) {
    signal?.throwIfAborted();
    const thumbnail = await sharp(bytes, { failOn: 'error', limitInputPixels: 24_000_000 })
      .autoOrient().resize({ width: size, height: size, fit: 'inside', withoutEnlargement: true })
      .webp({ quality: 76, effort: 2 }).toBuffer();
    signal?.throwIfAborted();
    if (thumbnail.length <= thumbnailLimit) return 'data:image/webp;base64,' + thumbnail.toString('base64');
  }
}

async function buildPreview(raw: string): Promise<LinkPreview | null> {
  const url = new URL(raw);
  url.hash = '';
  const signal = AbortSignal.timeout(4_500);
  const id = videoId(url);
  let metadata: ReturnType<typeof pageMetadata> | undefined;
  let base = url;
  let socialVideo = socialVideoFromUrl(raw);
  if (id) {
    const endpoint = new URL('https://www.youtube.com/oembed');
    endpoint.search = new URLSearchParams({ url: 'https://www.youtube.com/watch?v=' + id, format: 'json' }).toString();
    const source = await readPublic(endpoint, new Set(['application/json']), 24 * 1024, signal).catch(() => null);
    if (source) {
      const data: unknown = JSON.parse(source.bytes.toString('utf8'));
      if (data && typeof data === 'object' && 'title' in data && typeof data.title === 'string') {
        metadata = {
          title: plain(data.title, 240),
          description: 'author_name' in data && typeof data.author_name === 'string' ? plain(data.author_name, 500) : '',
          image: 'https://i.ytimg.com/vi/' + id + '/mqdefault.jpg',
          video: true,
        };
      }
    }
  }
  if (socialVideo?.kind === 'tiktok') {
    const endpoint = new URL('https://www.tiktok.com/oembed');
    endpoint.searchParams.set('url', url.href);
    const source = await readPublic(endpoint, new Set(['application/json']), 48 * 1024, signal).catch(() => null);
    if (source) {
      try {
        const data = JSON.parse(source.bytes.toString('utf8')) as Record<string, unknown> | null;
        if (data && typeof data.title === 'string' && data.title.trim()) metadata = {
          title: plain(data.title, 240),
          description: typeof data.author_name === 'string' ? plain(data.author_name, 500) : '',
          image: typeof data.thumbnail_url === 'string' ? data.thumbnail_url : '',
          video: true,
        };
      } catch { /* Some links have only a regular page preview. */ }
    }
  }
  if (!metadata) {
    const source = await readPublic(url, html, 384 * 1024, signal, 0, (destination) => {
      socialVideo ??= socialVideoForPreview(raw, socialVideoFromUrl(destination.href));
    }).catch(() => null);
    if (source) {
      base = source.url;
      metadata = pageMetadata(source.bytes.toString('utf8'));
      if (metadata.canonical) socialVideo ??= socialVideoForPreview(raw, socialVideoFromUrl(metadata.canonical));
    }
  }
  const title = metadata?.title || localSocialPreview(raw)?.title ||
    (socialVideo && (socialVideo.kind === 'tiktok' ? 'TikTok video' : socialVideo.kind === 'facebook-reel' ? 'Facebook Reel' : 'Facebook video'));
  if (!title) return null;
  let thumbnail: string | undefined;
  if (metadata?.image) {
    try {
      const image = await readPublic(new URL(metadata.image, base), imageTypes, imageLimit, signal);
      if (image && (image.type === 'application/octet-stream' || rasterType(image.bytes) === image.type)) {
        thumbnail = await previewThumbnail(image.bytes, signal);
      }
    } catch { /* Keep the title and description if the remote image isn't usable. */ }
  }
  return { url: raw, title, ...(metadata?.description ? { description: metadata.description } : {}),
    ...(thumbnail ? { thumbnail } : {}), ...(metadata?.video || socialVideo ? { video: true } : {}), ...(socialVideo ? { socialVideo } : {}) };
}

const input = z.object({ url: z.string().min(8).max(2048).regex(/^https?:\/\//i) });

export function registerLinkPreviewRoute(app: FastifyInstance, { guards }: Pick<Context, 'guards'>) {
  let active = 0;
  app.post('/chat/link-preview', {
    preHandler: guards.requireAuth, bodyLimit: 4096,
    config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
  }, async (request, reply) => {
    const parsed = input.safeParse(request.body);
    if (!parsed.success || active >= 8) return { preview: null };
    reply.header('cache-control', 'no-store');
    active++;
    try {
      return { preview: await buildPreview(parsed.data.url).catch(() => null) };
    } finally {
      active--;
    }
  });
}
