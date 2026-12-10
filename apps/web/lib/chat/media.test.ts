import { afterEach, describe, expect, it, vi } from 'vitest';
import { fileEncryptor, ready } from '@talkie/e2ee';
import { attachmentAvailable, attachmentMime, cachedAttachment, clearAttachmentCache, embeddedThumb, kindOf, openAttachment, primeAttachment } from './media';

describe('chat attachment display', () => {
  afterEach(clearAttachmentCache);

  it('only accepts bounded embedded raster previews', () => {
    expect(embeddedThumb('data:image/png;base64,AAAA')).toBeDefined();
    expect(embeddedThumb('data:image/jpeg;base64,AAAA')).toBeDefined();
    expect(embeddedThumb('https://example.test/preview.png')).toBeUndefined();
    expect(embeddedThumb('data:image/svg+xml;base64,AAAA')).toBeUndefined();
    expect(embeddedThumb(`data:image/png;base64,${'A'.repeat(32_769)}`)).toBeUndefined();
  });

  it('classifies pictures, videos and PDFs when the picker does not supply a MIME type', () => {
    expect(kindOf(new File(['photo'], 'photo.JPG'))).toBe('image');
    expect(kindOf(new File(['video'], 'movie.mov', { type: 'application/octet-stream' }))).toBe('video');
    expect(attachmentMime(new File(['doc'], 'scan.PDF'))).toBe('application/pdf');
    expect(kindOf(new File(['doc'], 'scan.PDF'))).toBe('document');
  });

  it('requires the same encrypted attachment reference and clears on account teardown', () => {
    const attachment = { mediaId: '42', key: 'key', header: 'header' };
    primeAttachment(attachment, new Blob(['photo']));
    expect(cachedAttachment(attachment)).toBeDefined();
    expect(cachedAttachment({ ...attachment, key: 'other' })).toBeUndefined();
    expect(cachedAttachment({ ...attachment, header: 'other' })).toBeUndefined();
    clearAttachmentCache();
    expect(cachedAttachment(attachment)).toBeUndefined();
  });

  it('makes Forward available only after the encrypted file has been downloaded and verified', async () => {
    await ready();
    const data = new TextEncoder().encode('downloaded document');
    const crypt = fileEncryptor();
    const encrypted = crypt.push(data, true);
    const attachment = { mediaId: '42', key: crypt.key, header: crypt.header, mime: 'application/pdf', name: 'notes.pdf', size: data.length };
    let respond!: (response: Response) => void;
    vi.stubGlobal('fetch', () => new Promise<Response>((resolve) => { respond = resolve; }));
    try {
      const job = openAttachment(attachment);
      expect(cachedAttachment(attachment)).toBe(job);
      expect(attachmentAvailable(attachment)).toBe(false);
      await vi.waitFor(() => expect(respond).toBeTypeOf('function'));
      respond(new Response(encrypted as BodyInit));
      await job;
      expect(attachmentAvailable(attachment)).toBe(true);
      expect(attachmentAvailable({ ...attachment, header: 'different' })).toBe(false);
      clearAttachmentCache();
      expect(attachmentAvailable(attachment)).toBe(false);
    } finally {
      vi.unstubAllGlobals();
    }
  });
});
