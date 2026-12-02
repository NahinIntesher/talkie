'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { Bluetooth, Check, Headphones, Speaker, Volume2 } from 'lucide-react';
import { Room, type Room as LiveRoom } from 'livekit-client';
import { useI18n } from '@/lib/i18n';

/** Browsers that can route a call to another speaker or headset (Chrome, Edge). */
const canPickOutput = () => typeof HTMLMediaElement !== 'undefined' && 'setSinkId' in HTMLMediaElement.prototype;

function iconFor(label: string) {
  const name = label.toLowerCase();
  if (['bluetooth', 'airpods', 'buds', 'hands-free', 'wireless', 'bt '].some((k) => name.includes(k))) return <Bluetooth className="size-5" aria-hidden />;
  if (['headphone', 'headset', 'earphone', 'usb', 'jack'].some((k) => name.includes(k))) return <Headphones className="size-5" aria-hidden />;
  return <Speaker className="size-5" aria-hidden />;
}

/**
 * The audio button for calls and meetings: lists the computer's speakers and headsets (Bluetooth too) and plays
 * the call through the one picked. Hidden where the browser can't switch outputs or there is only one.
 */
export function AudioOutputButton({ room, className, caption }: { room: LiveRoom | null; className: string; caption?: string }) {
  const { locale } = useI18n();
  const [devices, setDevices] = useState<MediaDeviceInfo[]>([]);
  const [active, setActive] = useState<string>('default');
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);

  const refresh = useCallback(async () => {
    if (!canPickOutput()) return;
    try {
      // Chrome lists the system default (and "communications") again next to the real device; show each device once.
      const all = await Room.getLocalDevices('audiooutput', false);
      const real = all.filter((d) => d.deviceId !== 'default' && d.deviceId !== 'communications');
      const list = real.length ? real : all.filter((d) => d.deviceId !== 'communications');
      setDevices(list);
      const current = room?.getActiveDevice('audiooutput');
      const fallback = all.find((d) => d.deviceId === 'default');
      const chosen =
        list.find((d) => d.deviceId === current) ?? (fallback && list.find((d) => d.groupId && d.groupId === fallback.groupId)) ?? list[0];
      if (chosen) setActive(chosen.deviceId);
    } catch {
      setDevices([]);
    }
  }, [room]);

  useEffect(() => {
    void refresh();
    navigator.mediaDevices?.addEventListener?.('devicechange', refresh);
    return () => navigator.mediaDevices?.removeEventListener?.('devicechange', refresh);
  }, [refresh]);

  useEffect(() => {
    if (!open) return;
    const onDown = (event: MouseEvent) => !box.current?.contains(event.target as Node) && setOpen(false);
    const onKey = (event: KeyboardEvent) => event.key === 'Escape' && setOpen(false);
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [open]);

  if (!room || devices.length < 2) return null;
  const label = locale === 'bn' ? 'অডিও আউটপুট' : 'Audio output';
  const current = devices.find((d) => d.deviceId === active) ?? devices[0]!;
  const nameOf = (d: MediaDeviceInfo) => (d.deviceId === 'default' ? (locale === 'bn' ? 'সিস্টেমের ডিফল্ট' : 'System default') : d.label || (locale === 'bn' ? 'স্পিকার' : 'Speaker'));

  return (
    <div ref={box} className={clsx('relative', caption && 'flex w-[3.6rem] shrink-0 flex-col items-center gap-1.5 sm:w-16')}>
      <button
        onClick={() => {
          void refresh();
          setOpen((v) => !v);
        }}
        aria-label={label}
        title={label}
        aria-haspopup="menu"
        aria-expanded={open}
        className={className}
      >
        {current.deviceId === 'default' ? <Volume2 className="size-5" aria-hidden /> : iconFor(current.label)}
      </button>
      {caption && <span className="max-w-full truncate text-[0.7rem] font-semibold text-white/65">{caption}</span>}
      <AnimatePresence>
        {open && (
          <motion.div
            role="menu"
            aria-label={label}
            initial={{ opacity: 0, y: 6, scale: 0.97 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, transition: { duration: 0 } }}
            transition={{ duration: 0.12 }}
            className="absolute bottom-full left-1/2 z-50 mb-3 w-72 -translate-x-1/2 overflow-hidden rounded-2xl border border-white/10 bg-[#111b21] p-1.5 text-white shadow-2xl"
          >
            <p className="px-3 pt-2 pb-1.5 text-xs font-bold tracking-wide text-white/55 uppercase">{label}</p>
            {devices.map((d) => (
              <button
                key={d.deviceId}
                role="menuitemradio"
                aria-checked={d.deviceId === current.deviceId}
                onClick={async () => {
                  setOpen(false);
                  try {
                    await room.switchActiveDevice('audiooutput', d.deviceId);
                    setActive(d.deviceId);
                  } catch {}
                }}
                className="flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left text-sm font-medium transition-colors hover:bg-white/10"
              >
                <span className={clsx('inline-flex size-9 shrink-0 items-center justify-center rounded-full', d.deviceId === current.deviceId ? 'bg-amber-400/20 text-amber-300' : 'bg-white/8 text-white/70')}>
                  {d.deviceId === 'default' ? <Volume2 className="size-[1.1rem]" aria-hidden /> : iconFor(d.label)}
                </span>
                <span className="min-w-0 flex-1 truncate">{nameOf(d)}</span>
                {d.deviceId === current.deviceId && <Check className="size-4 shrink-0 text-amber-300" aria-hidden />}
              </button>
            ))}
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
