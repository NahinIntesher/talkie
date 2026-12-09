'use client';

import { useEffect, useRef, useState, type ReactNode } from 'react';
import clsx from 'clsx';
import { MicOff, Hand, Pin, EllipsisVertical } from 'lucide-react';
import { Menu, type MenuItem } from '@/components/ui/overlay';
import { Track, type Participant } from 'livekit-client';
import { Avatar } from '@/components/ui/primitives';

/** One participant: their camera (or screen share), name, mute and speaking state. Falls back to the avatar. */
export function VideoTile({
  participant,
  name,
  avatarName,
  avatarUrl,
  source = Track.Source.Camera,
  mirror,
  className,
  compact,
  hand,
  pinned,
  onPin,
  fit = 'cover',
  menu,
  menuLabel = 'More options',
  onDoubleTap,
  meetingSurface = false,
}: {
  participant: Participant;
  name: string;
  /** Name used for the avatar initials when it differs from the label (e.g. "You"). */
  avatarName?: string;
  avatarUrl?: string | null;
  source?: Track.Source;
  mirror?: boolean;
  className?: string;
  compact?: boolean;
  hand?: boolean;
  pinned?: boolean;
  onPin?: () => void;
  fit?: 'cover' | 'contain';
  /** Options for this person (pin, and host actions); shown behind a ⋮ button on the tile. */
  menu?: MenuItem[];
  menuLabel?: string;
  onDoubleTap?: (element: HTMLDivElement) => void;
  meetingSurface?: boolean;
}) {
  const video = useRef<HTMLVideoElement>(null);
  const publication = participant.getTrackPublication(source);
  const track = publication?.track;
  const visible = !!track && !publication?.isMuted;

  useEffect(() => {
    const element = video.current;
    if (!track || !element) return;
    track.attach(element);
    return () => {
      track.detach(element);
    };
  }, [track]);

  const micMuted = !participant.isMicrophoneEnabled;
  return (
    <div
      onDoubleClick={onDoubleTap ? (event) => {
        if (!(event.target instanceof Element) || !event.target.closest('button')) onDoubleTap(event.currentTarget);
      } : undefined}
      className={clsx(
        'group relative overflow-hidden rounded-2xl transition-shadow duration-200',
        meetingSurface ? 'bg-[#192d37]' : 'bg-[#1a1d2e]',
        onDoubleTap && 'touch-manipulation',
        className,
      )}
    >
      <video ref={video} autoPlay playsInline muted={participant.isLocal} className={clsx('absolute inset-0 size-full', fit === 'cover' ? 'object-cover' : 'object-contain', mirror && 'scale-x-[-1]', !visible && 'invisible')} />
      {!visible && (
        <div className={clsx('absolute inset-0 flex items-center justify-center', !meetingSurface && 'bg-gradient-to-br from-[#202442] to-[#141625]')}>
          <Avatar name={avatarName ?? name} src={avatarUrl} size={compact ? 48 : 88} className={clsx(participant.isSpeaking && 'ring-4 ring-emerald-400/70')} />
        </div>
      )}
      {participant.isSpeaking && source === Track.Source.Camera && <span aria-hidden="true" className="pointer-events-none absolute inset-0 z-[1] rounded-[inherit] ring-[3px] ring-emerald-400 ring-inset" />}
      <div className={clsx('absolute bottom-0 flex min-w-0 items-center gap-1.5 text-white',
        meetingSurface ? 'bottom-2 left-2 max-w-[calc(100%-1rem)] rounded-lg bg-[#0d171e]/90 px-2.5 py-1' : 'inset-x-0 bg-gradient-to-t from-black/60 to-transparent px-3 pt-6 pb-2')}>
        {micMuted && source === Track.Source.Camera && <MicOff className="size-3.5 shrink-0 text-red-300" aria-label="Muted" />}
        <span className={clsx('truncate font-semibold drop-shadow', compact ? 'text-xs' : 'text-sm')}>{name}</span>
      </div>
      {hand && (
        <span className="absolute top-2 left-2 inline-flex size-8 animate-bounce items-center justify-center rounded-full bg-amber-400 text-black shadow" aria-label="Hand raised">
          <Hand className="size-4" />
        </span>
      )}
      {pinned && menu && (
        <span className="absolute top-2 left-2 inline-flex size-7 items-center justify-center rounded-full bg-black/50 text-white" aria-label="Pinned">
          <Pin className="size-3.5 fill-white" />
        </span>
      )}
      {menu ? (
        <div className="absolute top-2 right-2 opacity-100 transition-opacity sm:opacity-0 sm:group-focus-within:opacity-100 sm:group-hover:opacity-100">
          <Menu
            label={menuLabel}
            items={menu}
            trigger={(props) => (
              <button {...props} aria-label={menuLabel} title={menuLabel} className="inline-flex size-8 items-center justify-center rounded-full bg-black/55 text-white backdrop-blur hover:bg-black/70">
                <EllipsisVertical className="size-4" />
              </button>
            )}
          />
        </div>
      ) : (
        onPin && (
          <button onClick={onPin} aria-label={pinned ? 'Unpin' : 'Pin'} className={clsx('absolute top-2 right-2 inline-flex size-8 items-center justify-center rounded-full bg-black/50 text-white transition-opacity', pinned ? 'opacity-100' : 'opacity-0 group-hover:opacity-100 focus:opacity-100')}>
            <Pin className={clsx('size-4', pinned && 'fill-white')} />
          </button>
        )
      )}
    </div>
  );
}

/**
 * Google Meet-style gallery: every tile the same size, as large as the space allows, never overlapping;
 * the last row is centred. The number of columns is worked out from the space the stage really has.
 */
export function Gallery({ people, render, fitCameras = false }: { people: Participant[]; render: (p: Participant, compact: boolean) => ReactNode; fitCameras?: boolean }) {
  const box = useRef<HTMLDivElement>(null);
  const [size, setSize] = useState({ width: 0, height: 0 });
  useEffect(() => {
    const element = box.current;
    if (!element) return;
    const measure = () => setSize({ width: element.clientWidth, height: element.clientHeight });
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);
  const gap = 12;
  const pad = 12;
  const count = people.length;
  const width = Math.max(0, size.width - pad * 2);
  const height = Math.max(0, size.height - pad * 2);
  const cameraRatios = fitCameras ? people.map((person) => {
    const publication = person.getTrackPublication(Track.Source.Camera);
    if (publication?.isMuted) return null;
    const dims = publication?.track?.mediaStreamTrack.getSettings() ?? publication?.dimensions;
    return dims?.width && dims.height ? dims.width / dims.height : null;
  }) : [];
  const minRatio = fitCameras && (height > width || cameraRatios.some((ratio) => ratio !== null && ratio < 1)) ? 9 / 16 : 3 / 4;
  // Try every column count and keep the one with the biggest tiles. Tiles may be anywhere from
  // 16:9 to 3:4, so on a phone held upright people fill the screen instead of thin strips.
  let best = { tileWidth: 0, tileHeight: 0 };
  let bestArea = 0;
  for (let columns = 1; columns <= count; columns++) {
    const rows = Math.ceil(count / columns);
    const cellWidth = (width - gap * (columns - 1)) / columns;
    const cellHeight = (height - gap * (rows - 1)) / rows;
    if (cellWidth <= 0 || cellHeight <= 0) continue;
    const ratio = Math.min(16 / 9, Math.max(minRatio, cellWidth / cellHeight));
    const tileWidth = Math.min(cellWidth, cellHeight * ratio);
    const tileHeight = tileWidth / ratio;
    const area = fitCameras ? cameraRatios.reduce<number>((total, cameraRatio) => {
      if (!cameraRatio) return total + tileWidth * tileHeight;
      const visibleWidth = Math.min(tileWidth, tileHeight * cameraRatio);
      return total + visibleWidth * visibleWidth / cameraRatio;
    }, 0) : tileWidth * tileHeight;
    if (area > bestArea) {
      bestArea = area;
      best = { tileWidth, tileHeight };
    }
  }
  // Very many people on a small screen: keep tiles usable and let the stage scroll.
  const minimum = fitCameras ? (width < 420 ? 148 : 176) : 140;
  const needsScroll = fitCameras && (best.tileWidth < minimum || best.tileHeight < 96);
  const columns = Math.max(1, Math.min(count, Math.floor((width + gap) / (minimum + gap))));
  const tileWidth = needsScroll ? (width - gap * (columns - 1)) / columns : Math.max(best.tileWidth, Math.min(width, minimum));
  const tileHeight = needsScroll ? tileWidth / (minRatio < 3 / 4 ? 0.9 : 1.35) : best.tileWidth ? (tileWidth * best.tileHeight) / best.tileWidth : (tileWidth * 9) / 16;
  return (
    <div ref={box} className="scrollbar-thin min-h-0 flex-1 overflow-y-auto">
      <div className="flex min-h-full flex-wrap content-center items-center justify-center" style={{ gap, padding: pad }}>
        {size.width > 0 &&
          people.map((p) => (
            <div key={p.identity} style={{ width: tileWidth, height: tileHeight }} className={clsx('[&>*]:size-full', needsScroll && '[content-visibility:auto]')}>
              {render(p, tileWidth < 300)}
            </div>
          ))}
      </div>
    </div>
  );
}
