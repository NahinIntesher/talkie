import { describe, expect, it } from 'vitest';
import { randomBytes } from 'node:crypto';
import sharp from 'sharp';
import { localSocialPreview, previewUrl, readLinkPreview, readSocialVideo, socialPlayerUrl, socialVideoFromUrl } from '../packages/contracts/src/link-preview.ts';
import { pageMetadata, previewThumbnail, publicAddress, rasterType } from '../services/chat/src/link-preview.ts';

describe('shared link previews', () => {
  it('finds a URL in a caption without adjacent punctuation', () => {
    expect(previewUrl('দেখুন (https://www.youtube.com/watch?v=abc)!')).toBe('https://www.youtube.com/watch?v=abc');
    expect(previewUrl('https://example.org/docs/Topic_(math)')).toBe('https://example.org/docs/Topic_(math)');
    expect(previewUrl('https://name:pass@example.org/a')).toBeUndefined();
  });

  it('invalidates an edited URL and rejects remote and non-raster images', () => {
    const url = 'https://example.org/page';
    const metadata = { url, title: 'Shared article', thumbnail: 'https://example.org/image.png' };
    expect(readLinkPreview(metadata, 'Read ' + url)?.thumbnail).toBeUndefined();
    expect(readLinkPreview(metadata, 'https://example.org/other')).toBeUndefined();
    expect(readLinkPreview({ ...metadata, thumbnail: 'data:image/svg+xml;base64,AAAA' }, url)?.thumbnail).toBeUndefined();
    expect(readLinkPreview({ ...metadata, thumbnail: 'data:image/png;base64,AAAA' }, url)?.thumbnail).toBe('data:image/png;base64,AAAA');
  });

  it('plays exact public-provider video URLs and validates descriptors for redirects', () => {
    const reel = 'https://www.facebook.com/reel/2202394560311119/?mibextid=xyz';
    const tiktok = 'https://www.tiktok.com/@creator/video/6718335390845095173';
    const short = 'https://vm.tiktok.com/abcdef/';
    const embed = { kind: 'tiktok', id: '6718335390845095173' } as const;
    expect(localSocialPreview(tiktok)?.socialVideo).toEqual(embed);
    expect(socialPlayerUrl(embed)).toBe('https://www.tiktok.com/player/v1/6718335390845095173?autoplay=0&rel=0');
    expect(new URL(socialPlayerUrl(socialVideoFromUrl(reel)!)).searchParams.get('href')).toBe('https://www.facebook.com/reel/2202394560311119/');
    expect(readLinkPreview({ url: short, title: 'TikTok', socialVideo: embed }, short)?.socialVideo).toEqual(embed);
    expect(readLinkPreview({ url: short, title: 'Wrong provider', socialVideo: socialVideoFromUrl(reel) }, short)?.socialVideo).toBeUndefined();
    expect(readLinkPreview({ url: tiktok, title: 'Stale metadata', socialVideo: { ...embed, id: '99999' } }, tiktok)?.socialVideo).toEqual(embed);
    expect(socialVideoFromUrl('https://www.tiktok.com.evil.org/@x/video/6718335390845095173')).toBeUndefined();
    expect(socialVideoFromUrl('https://www.facebook.com/reel/abc/')).toBeUndefined();
    expect(readSocialVideo({ ...embed, id: '12345?next=out' })).toBeUndefined();
  });

  it('reads Open Graph fields, ignores script literals and handles quoted brackets and entities', () => {
    const html = '<head><script>const fake = `<meta property="og:title" content="wrong">`;</script>' +
      '<meta content="Tom &amp; Jerry > Friends" property="og:title">' +
      '<meta name="description" content="&#x09AC;&#x09BE;&#x0982;&#x09B2;&#x09BE;">' +
      '<meta property="og:image" content="/banner?size=2&amp;view=small">' +
      '<meta property="og:type" content="video.other"></head>';
    expect(pageMetadata(html)).toEqual({
      title: 'Tom & Jerry > Friends', description: 'বাংলা', image: '/banner?size=2&view=small', video: true,
    });
    expect(pageMetadata('<head><title>News &amp; weather</title></head>').title).toBe('News & weather');
    expect(rasterType(Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"></svg>'))).toBeUndefined();
  });

  it('uses official players for public YouTube, Instagram and Vimeo URLs without accepting arbitrary embed URLs', () => {
    const examples = [
      ['https://youtu.be/M7lc1UVf-VE?t=25', 'youtube', 'https://www.youtube-nocookie.com/embed/M7lc1UVf-VE'],
      ['https://www.youtube.com/shorts/M7lc1UVf-VE', 'youtube-shorts', 'https://www.youtube-nocookie.com/embed/M7lc1UVf-VE'],
      ['https://www.instagram.com/reel/CaSe_Code-1/', 'instagram-reel', 'https://www.instagram.com/reel/CaSe_Code-1/embed/'],
      ['https://vimeo.com/76979871', 'vimeo', 'https://player.vimeo.com/video/76979871'],
    ] as const;
    for (const [url, kind, player] of examples) {
      const preview = readLinkPreview({ url, title: 'Existing preview' }, url);
      expect(preview?.socialVideo?.kind).toBe(kind);
      expect(socialPlayerUrl(preview!.socialVideo!).split('?')[0]).toBe(player);
    }
    const share = 'https://www.instagram.com/share/reel/abcdefgh/';
    const instagram = socialVideoFromUrl(examples[2][0]);
    expect(readLinkPreview({ url: share, title: 'Resolved Reel', socialVideo: instagram }, share)?.socialVideo).toEqual(instagram);
    expect(readLinkPreview({ url: share, title: 'Mismatched Reel', socialVideo: socialVideoFromUrl(examples[0][0]) }, share)?.socialVideo).toBeUndefined();
    expect(socialVideoFromUrl('https://www.instagram.com.example.org/reel/CaSe_Code-1/')).toBeUndefined();
    expect(socialVideoFromUrl('https://vimeo.com/76979871/privatehash')).toBeUndefined();
  });

  it('permits only public destination address ranges', () => {
    for (const address of ['127.0.0.1', '10.0.0.1', '169.254.169.254', '100.64.0.1',
      '192.168.0.1', '172.16.1.1', '::1', '::ffff:127.0.0.1', '::ffff:7f00:1', 'fc00::1', 'fe80::1', '2001:db8::1', '2002::1']) {
      expect(publicAddress(address), address).toBe(false);
    }
    expect(publicAddress('1.1.1.1')).toBe(true);
    expect(publicAddress('2606:4700:4700::1111')).toBe(true);
  });

  it('encodes an OG image larger than the message budget as a bounded raster thumbnail', async () => {
    const width = 960, height = 540;
    const source = await sharp(randomBytes(width * height * 3), { raw: { width, height, channels: 3 } }).png().toBuffer();
    expect(source.length).toBeGreaterThan(48 * 1024);
    const thumbnail = await previewThumbnail(source);
    expect(thumbnail).toMatch(/^data:image\/webp;base64,/);
    const bytes = Buffer.from(thumbnail!.split(',')[1]!, 'base64');
    const info = await sharp(bytes).metadata();
    expect(bytes.length).toBeLessThanOrEqual(48 * 1024);
    expect(info.width).toBeLessThanOrEqual(480);
    const url = 'https://example.org/article';
    expect(readLinkPreview({ url, title: 'Article', thumbnail }, url)?.thumbnail).toBe(thumbnail);
    expect(await previewThumbnail(Buffer.from('<svg/>'))).toBeUndefined();
    expect(pageMetadata('<head><meta property="og:image:url" content="/og.webp"></head>').image).toBe('/og.webp');
  });
});
