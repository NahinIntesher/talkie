import { localSocialPreview, previewUrl, readLinkPreview } from '@talkie/contracts';
import { api } from '../api';

export async function createLinkPreview(text: string, signal?: AbortSignal) {
  const url = previewUrl(text);
  // Leave room for both base64 encodings and the original text in the encrypted body.
  if (!url || new TextEncoder().encode(text).length > 24_000) return;
  try {
    const timeout = AbortSignal.timeout(5_400);
    const { preview } = await api<{ preview: unknown }>('/chat/link-preview', {
      method: 'POST', body: { url }, signal: signal ? AbortSignal.any([signal, timeout]) : timeout,
    });
    return readLinkPreview(preview, text) ?? localSocialPreview(url);
  } catch {
    // A slow/unsupported site must still be shareable as an ordinary link.
    return signal?.aborted ? undefined : localSocialPreview(url);
  }
}
