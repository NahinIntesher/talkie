import { afterEach, describe, expect, it } from 'vitest';
import { cachedAttachment, clearAttachmentCache, embeddedThumb, primeAttachment } from './media';

describe('chat attachment display', () => {
  afterEach(clearAttachmentCache);

  it('only accepts bounded embedded raster previews', () => {
    expect(embeddedThumb('data:image/png;base64,AAAA')).toBeDefined();
    expect(embeddedThumb('data:image/jpeg;base64,AAAA')).toBeDefined();
    expect(embeddedThumb('https://example.test/preview.png')).toBeUndefined();
    expect(embeddedThumb('data:image/svg+xml;base64,AAAA')).toBeUndefined();
    expect(embeddedThumb(`data:image/png;base64,${'A'.repeat(32_769)}`)).toBeUndefined();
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
});
