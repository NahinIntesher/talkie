import type { Metadata } from 'next';
import { cookies } from 'next/headers';
import Link from 'next/link';
import { ArrowLeft, Check, Download, ShieldCheck } from 'lucide-react';
import { Logo } from '@/components/ui/primitives';
import release from '@/public/android-release.json';

export const metadata: Metadata = { title: 'Android update', description: 'Download the latest signed Talkie APK for Android.' };

const copy = {
  en: {
    home: 'Talkie home', back: 'Home', update: 'Update Talkie', app: 'Talkie for Android', upToDate: 'You’re up to date',
    newer: 'Newer than the public build', installed: 'Installed', latest: 'Latest', download: 'Download APK',
    again: 'Download again', signed: 'Signed APK', changes: 'What’s new',
  },
  bn: {
    home: 'Talkie হোম', back: 'হোম', update: 'Talkie আপডেট করুন', app: 'Android-এর জন্য Talkie', upToDate: 'সর্বশেষ সংস্করণ আছে',
    newer: 'প্রকাশিত বিল্ডের চেয়ে নতুন', installed: 'ইনস্টল করা', latest: 'সর্বশেষ', download: 'APK ডাউনলোড করুন',
    again: 'আবার ডাউনলোড করুন', signed: 'সাইন করা APK', changes: 'এই বিল্ডে যা নতুন',
  },
};

/** The Android robot's head, in Android green. */
function AndroidMark({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden className={className}>
      <path
        fill="currentColor"
        d="M17.6 9.48l1.84-3.18a.38.38 0 0 0-.66-.38l-1.87 3.23A11.4 11.4 0 0 0 12 8.1c-1.75 0-3.4.38-4.91 1.05L5.22 5.92a.38.38 0 1 0-.66.38L6.4 9.48A10.8 10.8 0 0 0 1 18h22a10.8 10.8 0 0 0-5.4-8.52zM7 15.25a1.25 1.25 0 1 1 0-2.5 1.25 1.25 0 0 1 0 2.5zm10 0a1.25 1.25 0 1 1 0-2.5 1.25 1.25 0 0 1 0 2.5z"
      />
    </svg>
  );
}

export default async function UpdatePage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const { from, lang } = await searchParams;
  const fallback = (await cookies()).get('talkie_locale')?.value;
  const locale = lang === 'en' || lang === 'bn' ? lang : fallback === 'en' ? 'en' : 'bn';
  const t = copy[locale];
  const installed = typeof from === 'string' && /^[1-9]\d{0,9}$/.test(from) ? Number(from) : null;
  const latest = release.version;
  const notes = (release as { notes?: Partial<Record<'bn' | 'en', string[]>> }).notes?.[locale];
  const format = new Intl.NumberFormat(locale, { maximumFractionDigits: 1, useGrouping: false });
  const size = `${format.format(release.sizeBytes / 1024 / 1024)} MB`;
  const behind = installed != null && installed < latest;
  const current = installed != null && installed === latest;
  const newer = installed != null && installed > latest;

  return (
    <div lang={locale} className="ambient relative flex min-h-dvh flex-col text-text">
      <div className="grid-fade pointer-events-none absolute inset-0 opacity-50" aria-hidden />
      <header className="relative z-10 mx-auto flex w-full max-w-6xl items-center justify-between px-4 py-4 sm:px-6">
        <Link href="/" aria-label={t.home}><Logo /></Link>
        <Link href="/" className="inline-flex h-10 items-center gap-2 rounded-full border border-border bg-surface px-4 text-sm font-bold text-muted transition-colors hover:text-text">
          <ArrowLeft className="size-4" aria-hidden />{t.back}
        </Link>
      </header>

      <main className="relative z-10 flex flex-1 items-start justify-center px-4 pt-6 pb-16 sm:items-center sm:pt-0">
        <div className="w-full max-w-[28rem]">
          <div className="glass overflow-hidden rounded-[2rem] border border-border p-6 shadow-float sm:p-9">
            <div className="flex items-center gap-4">
              <span className="grid size-16 shrink-0 place-items-center rounded-[1.25rem] bg-[#3ddc84]/15 text-[#1f9d58] ring-1 ring-[#3ddc84]/30 dark:text-[#3ddc84]">
                <AndroidMark className="size-9" />
              </span>
              <div className="min-w-0">
                <h1 className="text-2xl font-extrabold tracking-tight">{behind ? t.update : t.app}</h1>
                {(current || newer) && (
                  <p className="mt-1 inline-flex items-center gap-1.5 text-sm font-semibold text-success">
                    <Check className="size-4" aria-hidden />{current ? t.upToDate : t.newer}
                  </p>
                )}
              </div>
            </div>

            <div className="mt-6 grid grid-cols-2 gap-2.5">
              {installed != null && (
                <div className="rounded-2xl bg-surface-2 px-4 py-3">
                  <p className="text-xs font-semibold text-muted">{t.installed}</p>
                  <p className="mt-0.5 text-xl font-extrabold tabular-nums">{format.format(installed)}</p>
                </div>
              )}
              <div className={installed != null ? 'rounded-2xl bg-brand-soft px-4 py-3' : 'col-span-2 rounded-2xl bg-brand-soft px-4 py-3'}>
                <p className="text-xs font-semibold text-muted">{t.latest}</p>
                <p className="mt-0.5 text-xl font-extrabold text-brand tabular-nums">{format.format(latest)}</p>
              </div>
            </div>

            {!newer && (
              <a
                href={`/Talkie.apk?v=${latest}`}
                download="Talkie.apk"
                className="bg-brand-gradient mt-6 flex h-13 w-full items-center justify-center gap-2.5 rounded-2xl px-7 text-base font-bold text-on-brand shadow-[0_10px_30px_-10px_var(--brand)] transition hover:brightness-110 hover:shadow-[0_14px_34px_-10px_var(--brand)] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-[var(--ring)] active:brightness-95"
              >
                <Download className="size-5 shrink-0" aria-hidden />{current ? t.again : t.download}
              </a>
            )}
            <p className="mt-3 flex items-center justify-center gap-1.5 text-xs font-medium text-muted">
              <ShieldCheck className="size-3.5" aria-hidden />{t.signed}<span aria-hidden>·</span>{size}<span aria-hidden>·</span>ARM64
            </p>

            {!!notes?.length && (
              <section className="mt-7 border-t border-border pt-5">
                <h2 className="text-sm font-bold">{t.changes}</h2>
                <ul className="mt-3 space-y-2.5">
                  {notes.map((note) => (
                    <li key={note} className="flex gap-2.5 text-sm leading-relaxed text-muted">
                      <span className="mt-0.5 grid size-5 shrink-0 place-items-center rounded-full bg-brand-soft text-brand"><Check className="size-3" aria-hidden /></span>
                      <span>{note}</span>
                    </li>
                  ))}
                </ul>
              </section>
            )}
          </div>
        </div>
      </main>
    </div>
  );
}
