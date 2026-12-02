'use client';

import clsx from 'clsx';
import { Check, DoorOpen, Globe, ShieldCheck } from 'lucide-react';
import type { MeetingInfo } from '@talkie/contracts';
import { useI18n } from '@/lib/i18n';

const copy = {
  en: {
    access: 'Who can join without asking',
    open: 'Anyone with the link',
    openNote: 'No one waits to be let in',
    trusted: 'Only invited people',
    trustedNote: 'Others with the link ask to join',
    restricted: 'Only invited people, no one else',
    restrictedNote: 'Others can’t even ask',
  },
  bn: {
    access: 'কে অনুমতি ছাড়া ঢুকতে পারবে',
    open: 'লিংক থাকলেই যে কেউ',
    openNote: 'কাউকে অপেক্ষা করতে হবে না',
    trusted: 'শুধু আমন্ত্রিতরা',
    trustedNote: 'লিংক পাওয়া অন্যরা অনুমতি চাইবে',
    restricted: 'শুধু আমন্ত্রিতরা, আর কেউ না',
    restrictedNote: 'অন্যরা অনুমতিও চাইতে পারবে না',
  },
};

/** The three ways in, as cards: the host picks one when creating a meeting and can change it any time. */
export function AccessPicker({ value, onChange, label = true }: { value: MeetingInfo['access']; onChange: (value: MeetingInfo['access']) => void; label?: boolean }) {
  const { locale } = useI18n();
  const t = copy[locale];
  const options = [
    { value: 'open' as const, icon: Globe, label: t.open, note: t.openNote },
    { value: 'trusted' as const, icon: DoorOpen, label: t.trusted, note: t.trustedNote },
    { value: 'restricted' as const, icon: ShieldCheck, label: t.restricted, note: t.restrictedNote },
  ];
  return (
    <fieldset className="space-y-2">
      <legend className={label ? 'mb-2 text-sm font-bold' : 'sr-only'}>{t.access}</legend>
      {options.map((option) => (
        <label
          key={option.value}
          className={clsx('flex cursor-pointer items-center gap-3 rounded-2xl border p-3 transition-colors', value === option.value ? 'border-brand bg-brand-soft' : 'border-border hover:bg-surface-2')}
        >
          <input type="radio" name="meeting-access" value={option.value} checked={value === option.value} onChange={() => onChange(option.value)} className="sr-only" />
          <span className={clsx('inline-flex size-10 shrink-0 items-center justify-center rounded-xl', value === option.value ? 'bg-brand text-on-brand' : 'bg-surface-2 text-muted')}>
            <option.icon className="size-5" aria-hidden />
          </span>
          <span className="min-w-0 flex-1">
            <span className="block text-sm font-bold">{option.label}</span>
            <span className="block text-xs font-semibold text-subtle">{option.note}</span>
          </span>
          {value === option.value && <Check className="size-5 shrink-0 text-brand" aria-hidden />}
        </label>
      ))}
    </fieldset>
  );
}
