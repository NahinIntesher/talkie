'use client';

import { useEffect, useRef, useState, type PointerEvent } from 'react';
import { Minus, Plus, SendHorizontal } from 'lucide-react';
import { Button, IconButton } from '@/components/ui/primitives';
import { useI18n } from '@/lib/i18n';

type Point = { x: number; y: number };
type Placement = Point & { scale: number };
const clamp = (value: number, min: number, max: number) => Math.min(max, Math.max(min, value));

function paint(canvas: HTMLCanvasElement, image: HTMLImageElement, text: string, placement: Placement) {
  const context = canvas.getContext('2d');
  if (!context) return false;
  const { width, height } = canvas;
  context.clearRect(0, 0, width, height);
  context.drawImage(image, 0, 0, width, height);
  if (!text) return true;

  const shortSide = Math.min(width, height);
  const fontSize = shortSide * 0.075 * placement.scale;
  const lineHeight = fontSize * 1.18;
  const padding = shortSide * 0.04;
  const maxWidth = width * 0.86;
  context.font = `800 ${fontSize}px system-ui, sans-serif`;
  const lines: string[] = [];
  const graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
  for (const paragraph of text.split('\n')) {
    let line = '';
    for (const word of paragraph.split(/\s+/)) {
      const joined = line ? `${line} ${word}` : word;
      if (context.measureText(joined).width <= maxWidth) {
        line = joined;
        continue;
      }
      if (line) lines.push(line);
      line = '';
      for (const { segment } of graphemes.segment(word)) {
        if (line && context.measureText(line + segment).width > maxWidth) {
          lines.push(line);
          line = '';
        }
        line += segment;
      }
    }
    lines.push(line);
  }
  const visible = lines.slice(0, Math.min(5, Math.floor((height - padding * 2) / lineHeight)));
  if (visible.length < lines.length) visible[visible.length - 1] += '…';
  const halfWidth = Math.min(maxWidth, Math.max(...visible.map((line) => context.measureText(line).width))) / 2;
  const x = padding + halfWidth + placement.x * (width - 2 * (padding + halfWidth));
  const y = padding + placement.y * (height - padding * 2 - visible.length * lineHeight);
  context.save();
  context.textAlign = 'center';
  context.textBaseline = 'middle';
  context.fillStyle = 'white';
  context.shadowColor = '#000';
  context.shadowBlur = fontSize * 0.22;
  visible.forEach((line, index) => context.fillText(line, x, y + (index + 0.5) * lineHeight, maxWidth));
  context.restore();
  return true;
}

export function StatusPhotoEditor({ file, onShare }: { file: File; onShare: (file: File) => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  const preview = useRef<HTMLCanvasElement>(null);
  const pointers = useRef(new Map<number, Point>());
  const [image, setImage] = useState<HTMLImageElement>();
  const [text, setText] = useState('');
  const [placement, setPlacement] = useState<Placement>({ x: 0.5, y: 0.5, scale: 1 });
  const [preparing, setPreparing] = useState(false);
  const [error, setError] = useState(false);
  const photoText = text.trim();

  useEffect(() => {
    const url = URL.createObjectURL(file);
    const photo = new Image();
    photo.onload = () => setImage(photo);
    photo.onerror = () => setError(true);
    photo.src = url;
    return () => {
      photo.onload = photo.onerror = null;
      URL.revokeObjectURL(url);
    };
  }, [file]);

  useEffect(() => {
    if (!image || !preview.current) return;
    paint(preview.current, image, photoText, placement);
  }, [image, photoText, placement]);

  function move(event: PointerEvent<HTMLCanvasElement>) {
    const active = pointers.current;
    const old = active.get(event.pointerId);
    if (!old) return;
    const next = { x: event.clientX, y: event.clientY };
    const other = [...active.entries()].find(([id]) => id !== event.pointerId)?.[1];
    active.set(event.pointerId, next);
    const box = event.currentTarget.getBoundingClientRect();
    const oldDistance = other ? Math.hypot(old.x - other.x, old.y - other.y) : 0;
    const ratio = other && oldDistance > 4 ? Math.hypot(next.x - other.x, next.y - other.y) / oldDistance : 1;
    const fingers = other ? 2 : 1;
    setPlacement((current) => ({
      x: clamp(current.x + (next.x - old.x) / (fingers * box.width), 0, 1),
      y: clamp(current.y + (next.y - old.y) / (fingers * box.height), 0, 1),
      scale: clamp(current.scale * ratio, 0.65, 2.2),
    }));
  }

  const zoom = (ratio: number) => setPlacement((current) => ({ ...current, scale: clamp(current.scale * ratio, 0.65, 2.2) }));

  async function share() {
    if (!image || preparing) return;
    if (!photoText) return onShare(file);
    const source = preview.current;
    setPreparing(true);
    setError(false);
    try {
      const canvas = document.createElement('canvas');
      const ratio = Math.min(1, 2560 / Math.max(image.naturalWidth, image.naturalHeight));
      canvas.width = Math.max(1, Math.round(image.naturalWidth * ratio));
      canvas.height = Math.max(1, Math.round(image.naturalHeight * ratio));
      if (!paint(canvas, image, photoText, placement)) throw new Error('Canvas unavailable');
      const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/png'));
      if (preview.current !== source) return;
      if (!blob) throw new Error('Could not export photo');
      onShare(new File([blob], `${file.name.replace(/\.[^.]+$/, '')}.png`, { type: blob.type }));
    } catch {
      setError(true);
      setPreparing(false);
    }
  }

  const ratio = image ? Math.min(1, 850 / Math.max(image.naturalWidth, image.naturalHeight)) : 1;
  const photoLabel = bn ? 'ছবির প্রিভিউ' : 'Photo preview';
  return (
    <div className="space-y-3 px-4 pb-4 sm:px-5 sm:pb-5">
      <div className="flex justify-center overflow-hidden rounded-2xl bg-black">
        {image ? (
          <canvas
            ref={preview}
            width={Math.max(1, Math.round(image.naturalWidth * ratio))}
            height={Math.max(1, Math.round(image.naturalHeight * ratio))}
            style={{ width: `min(100%, calc(min(46dvh, 400px) * ${image.naturalWidth / image.naturalHeight}))` }}
            className={photoText ? 'h-auto touch-none select-none cursor-grab active:cursor-grabbing' : 'h-auto'}
            aria-label={photoLabel}
            tabIndex={photoText ? 0 : undefined}
            onKeyDown={(event) => {
              const dx = Number(event.key === 'ArrowRight') - Number(event.key === 'ArrowLeft');
              const dy = Number(event.key === 'ArrowDown') - Number(event.key === 'ArrowUp');
              if ((!dx && !dy) || preparing) return;
              event.preventDefault();
              setPlacement((current) => ({ ...current, x: clamp(current.x + dx * 0.04, 0, 1), y: clamp(current.y + dy * 0.04, 0, 1) }));
            }}
            onPointerDown={(event) => {
              if (!photoText || preparing || event.button !== 0 || pointers.current.size >= 2) return;
              event.currentTarget.setPointerCapture(event.pointerId);
              pointers.current.set(event.pointerId, { x: event.clientX, y: event.clientY });
            }}
            onPointerMove={move}
            onLostPointerCapture={(event) => pointers.current.delete(event.pointerId)}
          />
        ) : !error && <p role="status" className="p-5 text-white">{bn ? 'ছবি লোড হচ্ছে…' : 'Loading photo…'}</p>}
      </div>
      {photoText && (
        <div className="flex items-center justify-between gap-2 text-sm text-muted">
          <span>{bn ? 'লেখা টেনে সরান। দুই আঙুলে মাপ বদলান।' : 'Drag the text. Pinch to resize.'}</span>
          <div className="flex shrink-0 gap-1">
            <IconButton label={bn ? 'ছোট করুন' : 'Smaller text'} onClick={() => zoom(1 / 1.2)} disabled={preparing}><Minus className="size-5" /></IconButton>
            <IconButton label={bn ? 'বড় করুন' : 'Larger text'} onClick={() => zoom(1.2)} disabled={preparing}><Plus className="size-5" /></IconButton>
          </div>
        </div>
      )}
      <label className="block">
        <span className="sr-only">{bn ? 'ছবিতে লেখা যোগ করুন' : 'Add text to photo'}</span>
        <textarea value={text} onChange={(event) => setText(event.target.value)} rows={2} maxLength={160} disabled={preparing} placeholder={bn ? 'ছবিতে লেখা যোগ করুন' : 'Add text to photo'} className="w-full resize-none rounded-xl border border-border-strong bg-surface px-3 py-2 outline-none focus:ring-1 focus:ring-[var(--ring-field)]" />
      </label>
      {error && <p role="alert" className="text-sm text-danger">{bn ? 'ছবিটি তৈরি করা যায়নি। আবার চেষ্টা করুন।' : 'Could not prepare the photo. Try again.'}</p>}
      <div className="flex justify-end">
        <Button onClick={() => void share()} disabled={!image} loading={preparing} leading={<SendHorizontal className="size-4" />}>{bn ? 'শেয়ার' : 'Share'}</Button>
      </div>
    </div>
  );
}
