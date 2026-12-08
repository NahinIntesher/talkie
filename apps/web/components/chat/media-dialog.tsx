'use client';

import { useState } from 'react';
import clsx from 'clsx';
import { History, Link2, Play } from 'lucide-react';
import type { AttachmentRef } from '@talkie/contracts';
import { Dialog } from '@/components/ui/overlay';
import { Button } from '@/components/ui/primitives';
import { EmptyState } from '@/components/ui/empty-state';
import { useI18n } from '@/lib/i18n';
import { nameOf, useChat, type ChatMessage } from '@/lib/chat/store';
import { dayLabel } from '@/lib/chat/strings';
import { loadOlder } from '@/lib/chat/engine';
import { attachmentIsVideo, DocumentAttachment, ImageAttachment, MediaGallery, VideoAttachment } from './attachments';

const linkPattern = /https?:\/\/[^\s<>()]+[^\s<>().,!?;:]/gi;
type Tab = 'media' | 'docs' | 'links';

/** WhatsApp's "Media, links and docs" for one chat, newest first; older messages load on request. */
export function MediaDialog({ conversationId, open, onClose }: { conversationId: string; open: boolean; onClose: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const state = useChat();
  const thread = state.threads[conversationId];
  const [tab, setTab] = useState<Tab>('media');
  const [loading, setLoading] = useState(false);
  const [gallery, setGallery] = useState<{ m: ChatMessage; a: AttachmentRef } | null>(null);
  const items = [...(thread?.items ?? [])].reverse().filter((m: ChatMessage) => !m.deletedAt && m.body);
  const media = items.flatMap((m) => (m.kind === 'image' || m.kind === 'video') ? ((m.body?.attachments as AttachmentRef[] | undefined) ?? []).map((a) => ({ m, a })) : []);
  const docs = items.flatMap((m) => m.kind === 'document' ? ((m.body?.attachments as AttachmentRef[] | undefined) ?? []).map((a) => ({ m, a })) : []);
  const links = items.flatMap((m) => [...(m.body?.text ?? '').matchAll(linkPattern)].map((match) => ({ m, url: match[0] })));
  const more = async () => {
    setLoading(true);
    try { await loadOlder(conversationId); } finally { setLoading(false); }
  };
  const tabs: Array<[Tab, string, number]> = [['media', bn ? 'মিডিয়া' : 'Media', media.length], ['docs', bn ? 'ডকস' : 'Docs', docs.length], ['links', bn ? 'লিংক' : 'Links', links.length]];
  const footer = thread?.hasMore && (
    <div className="flex justify-center py-4">
      <Button variant="secondary" size="sm" loading={loading} leading={<History className="size-4" />} onClick={() => void more()}>{bn ? 'আরও পুরোনো দেখুন' : 'Load older'}</Button>
    </div>
  );

  return (
    <>
    <Dialog open={open && !gallery} onClose={onClose} title={bn ? 'মিডিয়া, লিংক ও ডকস' : 'Media, links and docs'} wide>
      <div role="tablist" className="mx-5 mb-3 grid grid-cols-3 rounded-xl bg-surface-2 p-1">
        {tabs.map(([key, label]) => (
          <button key={key} role="tab" aria-selected={tab === key} type="button" onClick={() => setTab(key)}
            className={clsx('h-9 rounded-lg text-sm font-bold transition-colors', tab === key ? 'bg-surface text-brand shadow-soft' : 'text-muted hover:text-text')}>
            {label}
          </button>
        ))}
      </div>
      <div className="scrollbar-thin max-h-[62dvh] min-h-64 overflow-y-auto px-5 pb-5">
        {tab === 'media' && (media.length ? (
          <div className="grid grid-cols-3 gap-1 sm:grid-cols-4">
            {media.map(({ m, a }) => attachmentIsVideo(m.kind, a)
              ? <div key={`${m.id}/${a.mediaId}`} className="relative aspect-square overflow-hidden rounded-md bg-surface-3">
                  <VideoAttachment attachment={a} uploading={null} tile onOpen={() => setGallery({ m, a })} />
                  <Play className="pointer-events-none absolute bottom-1.5 left-1.5 size-4 fill-white text-white drop-shadow" aria-hidden />
                </div>
              : <div key={`${m.id}/${a.mediaId}`} className="aspect-square overflow-hidden rounded-md"><ImageAttachment attachment={a} uploading={null} tile onOpen={() => setGallery({ m, a })} /></div>)}
          </div>
        ) : <EmptyState kind="media" compact title={bn ? 'কোনো ছবি বা ভিডিও নেই' : 'No photos or videos'} />)}
        {tab === 'docs' && (docs.length ? (
          <div className="space-y-2.5">
            {docs.map(({ m, a }) => (
              <div key={a.mediaId}>
                <p className="mb-1 px-1 text-xs font-bold text-subtle">{nameOf(state, m.senderId, bn ? 'আপনি' : 'You')} · {dayLabel(m.createdAt, locale)}</p>
                <div className="rounded-2xl border border-border bg-surface-2 p-1.5"><DocumentAttachment attachment={a} uploading={null} mine={false} /></div>
              </div>
            ))}
          </div>
        ) : <EmptyState kind="search" compact title={bn ? 'কোনো ফাইল নেই' : 'No documents'} />)}
        {tab === 'links' && (links.length ? (
          <ul className="divide-y divide-border">
            {links.map(({ m, url }, index) => {
              let host = url;
              try { host = new URL(url).host; } catch { /* keep the raw text */ }
              return (
                <li key={`${m.id}-${index}`}>
                  <a href={url} target="_blank" rel="noopener noreferrer" className="flex items-center gap-3 rounded-xl px-2 py-3 transition-colors hover:bg-surface-2">
                    <span className="grid size-11 shrink-0 place-items-center rounded-xl bg-brand-soft text-brand"><Link2 className="size-5" aria-hidden /></span>
                    <span className="min-w-0 flex-1">
                      <span className="block truncate font-bold">{host}</span>
                      <span className="block truncate text-sm text-brand">{url}</span>
                    </span>
                    <span className="shrink-0 text-xs font-semibold text-subtle">{dayLabel(m.createdAt, locale)}</span>
                  </a>
                </li>
              );
            })}
          </ul>
        ) : <EmptyState kind="link" compact title={bn ? 'কোনো লিংক নেই' : 'No links'} />)}
        {footer}
      </div>
    </Dialog>
    {open && gallery && <MediaGallery conversationId={conversationId} messageId={gallery.m.id} attachment={gallery.a} kind={gallery.m.kind} onClose={() => setGallery(null)} />}
    </>
  );
}
