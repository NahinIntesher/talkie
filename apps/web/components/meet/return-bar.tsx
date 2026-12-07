'use client';

import { useRef } from 'react';
import { useRouter } from 'next/navigation';
import { motion, useMotionValue } from 'motion/react';
import { Mic, MicOff, PhoneOff } from 'lucide-react';
import { leave, toggleMic, useMeet } from '@/lib/meet/engine';
import { useI18n } from '@/lib/i18n';

/** Where the pill was left, kept while the page stays open. */
const spot = { x: 0, y: 0 };

/** Small pill to get back to the meeting from anywhere in the app. Drag it out of the way. */
export function ReturnBar() {
  const router = useRouter();
  const { locale } = useI18n();
  const code = useMeet(state => state.code);
  const micOn = useMeet(state => state.micOn);
  const bounds = useRef<HTMLDivElement>(null);
  const moved = useRef(false);
  const x = useMotionValue(spot.x);
  const y = useMotionValue(spot.y);
  const bn = locale === 'bn';
  return (
    <div ref={bounds} className="pointer-events-none fixed inset-2 z-[105] flex justify-center">
      <motion.div
        drag
        dragConstraints={bounds}
        dragElastic={0.06}
        dragMomentum={false}
        style={{ x, y }}
        initial={{ opacity: 0, scale: 0.9 }}
        animate={{ opacity: 1, scale: 1 }}
        whileDrag={{ scale: 1.04 }}
        onDragStart={() => { moved.current = true; }}
        onDragEnd={() => { spot.x = x.get(); spot.y = y.get(); }}
        className="pointer-events-auto flex h-11 cursor-grab touch-none items-center gap-1 self-start rounded-full bg-emerald-950/95 py-1 pr-1 pl-3 text-white shadow-[0_8px_30px_rgba(0,0,0,0.35)] ring-1 ring-white/10 backdrop-blur select-none active:cursor-grabbing"
      >
        <button
          onPointerDown={() => { moved.current = false; }}
          onClick={() => { if (!moved.current) router.push(`/meet/${code}`); }}
          className="flex items-center gap-2 pr-1.5 text-left"
          title={bn ? 'মিটিংয়ে ফিরুন' : 'Return to meeting'}
        >
          <span className="relative flex size-2.5">
            <span className="absolute inset-0 animate-ping rounded-full bg-emerald-400 opacity-70" />
            <span className="relative size-2.5 rounded-full bg-emerald-400" />
          </span>
          <span className="text-[13px] leading-none font-bold">{bn ? 'মিটিংয়ে ফিরুন' : 'Return'}</span>
          <span className="hidden font-mono text-[11px] leading-none text-emerald-200/80 sm:inline">{code}</span>
        </button>
        <button
          onPointerDownCapture={event => event.stopPropagation()}
          onClick={() => void toggleMic()}
          aria-label={micOn ? (bn ? 'মিউট' : 'Mute') : (bn ? 'আনমিউট' : 'Unmute')}
          title={micOn ? (bn ? 'মিউট' : 'Mute') : (bn ? 'আনমিউট' : 'Unmute')}
          className={micOn ? 'inline-flex size-9 items-center justify-center rounded-full bg-white/12 hover:bg-white/20' : 'inline-flex size-9 items-center justify-center rounded-full bg-white text-emerald-950 hover:bg-white/90'}
        >
          {micOn ? <Mic className="size-4" /> : <MicOff className="size-4" />}
        </button>
        <button
          onPointerDownCapture={event => event.stopPropagation()}
          onClick={() => void leave()}
          aria-label={bn ? 'বের হন' : 'Leave'}
          title={bn ? 'বের হন' : 'Leave'}
          className="inline-flex size-9 items-center justify-center rounded-full bg-red-600 hover:bg-red-500"
        >
          <PhoneOff className="size-4" />
        </button>
      </motion.div>
    </div>
  );
}
