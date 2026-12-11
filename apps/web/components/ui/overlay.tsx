'use client';

import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { AnimatePresence, motion } from 'motion/react';
import clsx from 'clsx';
import { X } from 'lucide-react';
import { IconButton } from './primitives';

/** Modal dialog: focus moves inside, Escape and backdrop close it, focus returns to the opener. */
export function Dialog({
  open,
  onClose,
  title,
  children,
  className,
  wide,
}: {
  open: boolean;
  onClose: () => void;
  title: string;
  children: ReactNode;
  className?: string;
  wide?: boolean;
}) {
  const panel = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const opener = document.activeElement as HTMLElement | null;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape' && Array.from(document.querySelectorAll('[role="dialog"][aria-modal="true"]')).at(-1) === panel.current) onClose();
    };
    document.addEventListener('keydown', onKey);
    setTimeout(() => panel.current?.querySelector<HTMLElement>('input, button:not([data-close]), [tabindex]')?.focus(), 30);
    return () => {
      document.removeEventListener('keydown', onKey);
      opener?.focus?.();
    };
  }, [open, onClose]);
  if (typeof document === 'undefined') return null;
  return createPortal(
    <AnimatePresence>
      {open && (
        <div className="fixed inset-0 z-[80] flex items-end justify-center sm:items-center sm:p-4">
          <motion.div className="absolute inset-0 bg-black/45 backdrop-blur-[2px]" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
          <motion.div
            ref={panel}
            role="dialog"
            aria-modal="true"
            aria-label={title}
            initial={{ opacity: 0, y: 40, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: 30, scale: 0.98 }}
            className={clsx(
              'relative flex max-h-[92dvh] w-full flex-col overflow-hidden rounded-t-[1.75rem] border border-border bg-surface shadow-float sm:rounded-[1.75rem]',
              wide ? 'sm:max-w-xl' : 'sm:max-w-md',
              className,
            )}
          >
            <div className="flex min-w-0 items-center justify-between gap-2 px-5 pt-4 pb-2">
              <h2 className="min-w-0 flex-1 truncate text-lg font-bold" title={title}>{title}</h2>
              <IconButton label="Close" onClick={onClose} data-close>
                <X className="size-5" />
              </IconButton>
            </div>
            {children}
          </motion.div>
        </div>
      )}
    </AnimatePresence>,
    document.body,
  );
}

export interface MenuItem {
  label: string;
  icon?: ReactNode;
  onSelect: () => void;
  danger?: boolean;
  hidden?: boolean;
}

/** A small popup menu anchored to its trigger; arrow keys move, Enter selects, Escape closes. */
export function Menu({ trigger, items, align = 'end', label }: { trigger: (props: { onClick: () => void; 'aria-expanded': boolean; 'aria-haspopup': 'menu' }) => ReactNode; items: MenuItem[]; align?: 'start' | 'end'; label: string }) {
  const [open, setOpen] = useState(false);
  // The list is drawn above everything (so a small video tile or a scroll area never cuts it off)
  // and placed so it stays fully on screen: below the button, or above it near the bottom edge.
  const [place, setPlace] = useState<{ top?: number; bottom?: number; left?: number; right?: number; up: boolean }>({ up: false });
  const box = useRef<HTMLDivElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const visible = items.filter((item) => !item.hidden);
  const measure = () => {
    const rect = box.current?.getBoundingClientRect();
    if (!rect) return;
    const height = window.innerHeight;
    const width = window.innerWidth;
    const up = height - rect.bottom < Math.min(visible.length * 44 + 24, height * 0.5) && rect.top > height - rect.bottom;
    const next: typeof place = { up };
    if (up) next.bottom = height - rect.top + 6;
    else next.top = rect.bottom + 6;
    if (align === 'end') next.right = Math.max(8, width - rect.right);
    else next.left = Math.max(8, rect.left);
    setPlace(next);
  };
  const toggle = () => {
    if (!open) measure();
    setOpen((value) => !value);
  };
  // Keep the list inside the screen on narrow phones.
  useLayoutEffect(() => {
    if (!open || !list.current) return;
    const rect = list.current.getBoundingClientRect();
    const width = window.innerWidth;
    if (rect.left < 8) setPlace((p) => ({ ...p, left: 8, right: undefined }));
    else if (rect.right > width - 8) setPlace((p) => ({ ...p, right: 8, left: undefined }));
  }, [open, place.up]);
  useEffect(() => {
    if (!open) return;
    const inside = (target: EventTarget | null) => box.current?.contains(target as Node) || list.current?.contains(target as Node);
    const onDown = (event: MouseEvent | TouchEvent) => !inside(event.target) && setOpen(false);
    const onMove = () => setOpen(false);
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
      const buttons = [...(list.current?.querySelectorAll<HTMLButtonElement>('[role="menuitem"]') ?? [])];
      const index = buttons.indexOf(document.activeElement as HTMLButtonElement);
      if (event.key === 'ArrowDown') {
        event.preventDefault();
        buttons[(index + 1) % buttons.length]?.focus();
      } else if (event.key === 'ArrowUp') {
        event.preventDefault();
        buttons[(index - 1 + buttons.length) % buttons.length]?.focus();
      }
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('touchstart', onDown);
    document.addEventListener('keydown', onKey);
    window.addEventListener('resize', onMove);
    const timer = setTimeout(() => list.current?.querySelector<HTMLButtonElement>('[role="menuitem"]')?.focus({ preventScroll: true }), 10);
    return () => {
      clearTimeout(timer);
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('touchstart', onDown);
      document.removeEventListener('keydown', onKey);
      window.removeEventListener('resize', onMove);
    };
  }, [open]);
  return (
    <div ref={box} className="relative">
      {trigger({ onClick: toggle, 'aria-expanded': open, 'aria-haspopup': 'menu' })}
      {typeof document !== 'undefined' &&
        createPortal(
          <AnimatePresence>
            {open && (
              <motion.div
                ref={list}
                role="menu"
                aria-label={label}
                initial={{ opacity: 0, scale: 0.95, y: place.up ? 4 : -4 }}
                animate={{ opacity: 1, scale: 1, y: 0 }}
                exit={{ opacity: 0, scale: 0.95, y: place.up ? 4 : -4 }}
                transition={{ duration: 0.12 }}
                style={{ top: place.top, bottom: place.bottom, left: place.left, right: place.right }}
                className={clsx(
                  'fixed z-[200] max-h-[min(70dvh,34rem)] w-max max-w-[calc(100vw-1rem)] min-w-52 overflow-y-auto rounded-2xl border border-border bg-surface p-1.5 text-text shadow-float',
                  place.up ? 'origin-bottom' : 'origin-top',
                )}
              >
                {visible.map((item) => (
                  <button
                    key={item.label}
                    role="menuitem"
                    onClick={() => {
                      setOpen(false);
                      item.onSelect();
                    }}
                    className={clsx(
                      'flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left text-sm font-medium outline-none transition-colors',
                      item.danger ? 'text-danger hover:bg-danger-soft focus:bg-danger-soft' : 'hover:bg-surface-2 focus:bg-surface-2',
                    )}
                  >
                    {item.icon && <span className="shrink-0 text-muted [&>svg]:size-[1.05rem]">{item.icon}</span>}
                    {item.label}
                  </button>
                ))}
              </motion.div>
            )}
          </AnimatePresence>,
          document.body,
        )}
    </div>
  );
}
