'use client';

import { useEffect, useState } from 'react';
import { File as FileIcon, Loader2, Share2 } from 'lucide-react';
import type { AttachmentRef } from '@talkie/contracts';
import { Dialog } from '@/components/ui/overlay';
import { Button } from '@/components/ui/primitives';
import { cachedAttachment, openAttachment } from '@/lib/chat/media';
import { useI18n } from '@/lib/i18n';

export function ShareMessageDialog({ attachments, text, onClose }: { attachments: AttachmentRef[]; text?: string; onClose: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const [files, setFiles] = useState<File[]>();
  const [error, setError] = useState<'prepare' | 'unsupported' | 'share'>();
  useEffect(() => {
    const abort = new AbortController();
    if (!navigator.canShare?.({ files: attachments.map((attachment) => new File([], attachment.name, { type: attachment.mime })) })) {
      setError('unsupported');
      return;
    }
    void (async () => {
      const prepared: File[] = [];
      for (const attachment of attachments) {
        const url = await (cachedAttachment(attachment) ?? openAttachment(attachment));
        const response = await fetch(url, { signal: abort.signal });
        if (!response.ok) throw new Error('Attachment unavailable');
        prepared.push(new File([await response.blob()], attachment.name, { type: attachment.mime }));
      }
      if (!abort.signal.aborted) {
        if (navigator.canShare({ files: prepared })) setFiles(prepared);
        else setError('unsupported');
      }
    })().catch(() => { if (!abort.signal.aborted) setError('prepare'); });
    return () => abort.abort();
  }, [attachments]);
  function openShareSheet() {
    if (!files) return;
    setError(undefined);
    void navigator.share({ files, ...(text ? { text } : {}) }).then(onClose).catch((error) => {
      if (!(error instanceof DOMException && error.name === 'AbortError')) setError('share');
    });
  }
  const message = error === 'unsupported' ? (bn ? 'এই ব্রাউজার থেকে ফাইল শেয়ার করা যায় না।' : 'This browser can’t share these files.')
    : error === 'prepare' ? (bn ? 'ফাইল প্রস্তুত করা যায়নি।' : 'Couldn’t prepare the files.')
    : (bn ? 'শেয়ার করা যায়নি। আবার চেষ্টা করুন।' : 'Couldn’t share. Try again.');
  return <Dialog open title={bn ? 'অন্য অ্যাপে শেয়ার' : 'Share to another app'} onClose={onClose}>
    <div className="space-y-3 overflow-y-auto px-5 pb-5">
      <ul className="space-y-1.5">
        {attachments.map((attachment) => <li key={attachment.mediaId} className="flex items-center gap-2 rounded-xl bg-surface-2 px-3 py-2.5 text-sm">
          <FileIcon className="size-4 shrink-0 text-muted" aria-hidden /> <span className="truncate">{attachment.name}</span>
        </li>)}
      </ul>
      {error && <p role="alert" className="text-sm text-muted">{message}</p>}
      {!error && !files && <p role="status" className="flex items-center gap-2 text-sm text-muted"><Loader2 className="size-4 animate-spin" />
        {bn ? 'ফাইল প্রস্তুত হচ্ছে' : 'Preparing files'}</p>}
      {files && <Button type="button" block leading={<Share2 />} onClick={openShareSheet}>{bn ? 'শেয়ার করুন' : 'Share'}</Button>}
    </div>
  </Dialog>;
}
