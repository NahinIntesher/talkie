'use client';

import clsx from 'clsx';
import { useI18n } from '@/lib/i18n';

/** The Android app, served from the web app's public folder. */
export const APK_URL = '/Talkie.apk';

const copy = {
  en: { android: 'Android', apk: 'Download for', label: 'Download for Android', ios: 'App Store', play: 'Google Play', soon: 'Coming soon', getOn: 'Get it on', downloadOn: 'Download on' },
  bn: { android: 'Android', apk: 'ডাউনলোড করুন', label: 'Android অ্যাপ ডাউনলোড করুন', ios: 'App Store', play: 'Google Play', soon: 'শিগগিরই আসছে', getOn: '', downloadOn: '' },
};

function AndroidLogo({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="currentColor" aria-hidden>
      <path d="M17.6 9.48l1.84-3.18c.16-.31.04-.69-.26-.85-.29-.15-.65-.06-.83.22l-1.88 3.24c-2.86-1.21-6.08-1.21-8.94 0L5.65 5.67c-.19-.29-.58-.38-.87-.2-.28.18-.37.54-.22.83L6.4 9.48C3.3 11.25 1.28 14.44 1 18h22c-.28-3.56-2.3-6.75-5.4-8.52M7 15.25c-.69 0-1.25-.56-1.25-1.25s.56-1.25 1.25-1.25 1.25.56 1.25 1.25-.56 1.25-1.25 1.25m10 0c-.69 0-1.25-.56-1.25-1.25s.56-1.25 1.25-1.25 1.25.56 1.25 1.25-.56 1.25-1.25 1.25" />
    </svg>
  );
}

function AppleLogo({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="currentColor" aria-hidden>
      <path d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701" />
    </svg>
  );
}

function PlayLogo({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} fill="currentColor" aria-hidden>
      <path d="M22.018 13.298l-3.919 2.218-3.515-3.493 3.543-3.521 3.891 2.202a1.49 1.49 0 0 1 0 2.594zM1.337.924a1.486 1.486 0 0 0-.112.568v21.017c0 .217.045.419.124.6l11.155-11.087L1.337.924zm12.207 10.065l3.258-3.238L3.45.195a1.466 1.466 0 0 0-.946-.179l11.04 10.973zm0 2.067l-11 10.933c.298.036.612-.016.906-.183l13.324-7.54-3.23-3.21z" />
    </svg>
  );
}

const badge =
  'relative inline-flex min-h-[3.75rem] min-w-0 items-center gap-3 rounded-2xl px-3.5 py-3 text-left transition-[transform,box-shadow,background-color] duration-200 sm:px-4';

/**
 * App store badges: the Android app downloads now; the App Store and Google Play ones are shown as coming soon.
 * Colours come from the theme tokens, so they read well in light and dark.
 */
export function StoreButtons({ className }: { className?: string }) {
  const { locale } = useI18n();
  const t = copy[locale];
  // The one that works now spans the row; the two coming soon sit side by side under it.
  return (
    <div className={clsx('grid grid-cols-1 gap-x-3 gap-y-4 min-[360px]:grid-cols-2 sm:gap-4', className)}>
      <a
        href={APK_URL}
        download="Talkie.apk"
        aria-label={t.label}
        // Store-badge colours: black on the light theme, white on the dark theme (the page's text colour, inverted).
        className="group col-span-full flex min-h-[4.25rem] min-w-0 items-center gap-3 rounded-2xl bg-text px-3.5 py-3 text-bg shadow-card transition-[transform,box-shadow,opacity] duration-200 hover:-translate-y-0.5 hover:opacity-95 hover:shadow-float focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--brand)] sm:gap-3.5"
      >
        <span className="inline-flex size-10 shrink-0 items-center justify-center rounded-xl bg-[#3ddc84] shadow-sm sm:size-11">
          {/* Android's own colours: the dark robot on Android green, clear on the black and on the white button. */}
          <AndroidLogo className="size-7 text-[#073042] sm:size-8" />
        </span>
        {/* Wraps instead of cutting off on narrow phones and in Bangla. */}
        <span className="min-w-0 flex-1 leading-snug">
          <span className="block text-[clamp(0.92rem,3.4vw,1.02rem)] font-extrabold [overflow-wrap:anywhere]">{t.label}</span>
          <span className="mt-0.5 block text-xs font-bold opacity-70">Talkie.apk</span>
        </span>
        <span className="hidden size-10 shrink-0 items-center justify-center rounded-full bg-bg/12 transition-transform group-hover:translate-y-0.5 min-[340px]:inline-flex">
          <svg viewBox="0 0 24 24" className="size-5" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
            <path d="M12 4v11m-5-5 5 5 5-5M5 20h14" />
          </svg>
        </span>
      </a>
      <span aria-disabled="true" className={clsx(badge, 'cursor-default border border-border bg-surface text-text')}>
        <AppleLogo className="size-5 shrink-0 opacity-80 sm:size-6" />
        {/* "Coming soon" sits inside the button, so nothing hangs over the edge or crowds the button above. */}
        <span className="min-w-0 leading-tight">
          <span className="block text-[0.7rem] font-extrabold tracking-wide text-brand">{t.soon}</span>
          <span className="mt-0.5 block text-[0.95rem] font-extrabold [overflow-wrap:anywhere]">{t.ios}</span>
        </span>
      </span>
      <span aria-disabled="true" className={clsx(badge, 'cursor-default border border-border bg-surface text-text')}>
        <PlayLogo className="size-5 shrink-0 opacity-80 sm:size-6" />
        {/* "Coming soon" sits inside the button, so nothing hangs over the edge or crowds the button above. */}
        <span className="min-w-0 leading-tight">
          <span className="block text-[0.7rem] font-extrabold tracking-wide text-brand">{t.soon}</span>
          <span className="mt-0.5 block text-[0.95rem] font-extrabold [overflow-wrap:anywhere]">{t.play}</span>
        </span>
      </span>
    </div>
  );
}
