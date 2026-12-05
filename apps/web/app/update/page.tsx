import type { Metadata } from 'next';
import { cookies } from 'next/headers';
import Link from 'next/link';
import { ArrowLeft, ArrowUpRight, Download, ShieldCheck, Smartphone } from 'lucide-react';
import { Logo } from '@/components/ui/primitives';
import release from '@/public/android-release.json';

export const metadata: Metadata = { title: 'Android update', description: 'Download the latest signed Talkie APK for Android.' };

const copy = {
  en: {
    home: 'Talkie home', title: 'Update Talkie', latest: 'Talkie for Android',
    lead: 'Download the latest Talkie app for your Android phone.',
    current: 'Your app is up to date.', installedNewer: 'Your installed build is newer than the public download.',
    installed: 'Installed build', available: 'Latest build', download: 'Download APK',
    verified: 'Signed Talkie APK', instructions: 'After downloading',
    install: 'Open Talkie.apk from your Downloads and follow the Android installer.',
    keep: 'Install over your current Talkie app to keep your sign-in and chat data.',
    compatibility: 'For Android devices that support ARM64 (arm64-v8a).', changes: 'What’s new',
  },
  bn: {
    home: 'Talkie হোম', title: 'Talkie আপডেট করুন', latest: 'Android-এর জন্য Talkie',
    lead: 'আপনার Android ফোনের জন্য Talkie-এর সর্বশেষ সংস্করণ ডাউনলোড করুন।',
    current: 'সর্বশেষ বিল্ডটি আপনার ফোনে আছে।', installedNewer: 'আপনার ফোনে ডাউনলোডের জন্য প্রকাশিত বিল্ডের চেয়ে নতুন বিল্ড আছে।',
    installed: 'ইনস্টল করা বিল্ড', available: 'সর্বশেষ বিল্ড', download: 'APK ডাউনলোড করুন',
    verified: 'সাইন করা Talkie APK', instructions: 'ডাউনলোডের পরে',
    install: 'Downloads থেকে Talkie.apk খুলে Android-এর ইনস্টল করার ধাপগুলো অনুসরণ করুন।',
    keep: 'লগইন ও চ্যাটের ডেটা রাখতে বর্তমান Talkie অ্যাপের ওপরেই আপডেট ইনস্টল করুন।',
    compatibility: 'ARM64 (arm64-v8a) সমর্থিত Android ডিভাইসের জন্য।', changes: 'এই বিল্ডে যা নতুন',
  },
};

export default async function UpdatePage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const { from, lang } = await searchParams;
  const fallback = (await cookies()).get('talkie_locale')?.value;
  const locale = lang === 'en' || lang === 'bn' ? lang : fallback === 'en' ? 'en' : 'bn';
  const t = copy[locale];
  const installed = typeof from === 'string' && /^[1-9]\d{0,9}$/.test(from) ? Number(from) : null;
  const latest = release.version;
  const notes = (release as { notes?: Partial<Record<'bn' | 'en', string[]>> }).notes?.[locale];
  const format = new Intl.NumberFormat(locale, { maximumFractionDigits: 1, useGrouping: false });
  const downloadSize = `${format.format(release.sizeBytes / 1024 / 1024)} MiB`;
  const newerInstalled = installed != null && installed > latest;

  return (
    <main lang={locale} className="min-h-dvh bg-bg px-4 py-5 text-text sm:px-8 sm:py-8">
      <div className="mx-auto max-w-4xl">
        <header className="flex flex-wrap items-center justify-between gap-3">
          <Link href="/" aria-label={t.home}><Logo /></Link>
          <Link href="/" className="inline-flex min-h-11 items-center gap-2 rounded-full border border-border bg-surface px-4 text-sm font-bold text-muted hover:text-text">
            <ArrowLeft className="size-4" aria-hidden />{t.home}
          </Link>
        </header>

        <section className="relative mt-8 overflow-hidden rounded-[2rem] border border-[#2f3446] bg-[#151824] p-5 text-white shadow-float sm:mt-12 sm:p-9 lg:p-12">
          <div aria-hidden className="pointer-events-none absolute inset-0 bg-[radial-gradient(ellipse_at_top_right,#55401e,transparent_56%)]" />
          <div className="relative grid items-center gap-7 lg:grid-cols-[1fr_18rem] lg:gap-10">
            <div className="min-w-0">
              <div className="mb-6 grid size-14 place-items-center rounded-2xl bg-[#fbbf24] text-[#2a1700] sm:size-16">
                <Smartphone className="size-7" aria-hidden />
              </div>
              <h1 className="text-[clamp(2rem,6vw,3.7rem)] leading-[1.15] font-extrabold tracking-tight">{installed != null && installed < latest ? t.title : t.latest}</h1>
              <p className="mt-3 max-w-lg text-base leading-relaxed text-[#c9cdd9] sm:text-lg">{newerInstalled ? t.installedNewer : installed === latest ? t.current : t.lead}</p>
            </div>

            <div className="rounded-3xl border border-white/12 bg-[#242736] p-4 sm:p-5">
              <dl className="space-y-3">
                {installed != null && <div className="flex flex-wrap items-center justify-between gap-2 text-sm"><dt className="text-[#c9cdd9]">{t.installed}</dt><dd className="font-bold tabular-nums">{format.format(installed)}</dd></div>}
                <div className="flex flex-wrap items-center justify-between gap-2"><dt className="text-sm font-bold">{t.available}</dt><dd className="text-2xl font-extrabold text-[#fcd34d] tabular-nums">{format.format(latest)}</dd></div>
              </dl>
              {!newerInstalled && <a
                href={`/Talkie.apk?v=${latest}`}
                download="Talkie.apk"
                className="mt-5 flex min-h-13 w-full items-center justify-center gap-2 rounded-2xl bg-[#fbbf24] px-3 py-3 text-center text-base font-extrabold text-[#2a1700] transition-colors hover:bg-[#fcd34d] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-[#fcd34d]"
              >
                <Download className="size-5 shrink-0" aria-hidden />{t.download}
              </a>}
              <p className="mt-4 flex flex-wrap items-center justify-center gap-1.5 text-xs text-[#c9cdd9]"><ShieldCheck className="size-4" aria-hidden />{t.verified} <span aria-hidden>·</span> {downloadSize}</p>
              <p className="mt-2 text-center text-xs text-[#c9cdd9]">{t.compatibility}</p>
            </div>
          </div>
        </section>

        {!!notes?.length && <section className="mt-5 rounded-3xl border border-border bg-surface p-5 sm:p-6">
          <h2 className="text-lg font-bold">{t.changes}</h2>
          <ul className="mt-2 list-disc space-y-1 pl-5 text-sm text-muted">{notes.map((note) => <li key={note}>{note}</li>)}</ul>
        </section>}

        {!newerInstalled && <section className="mt-5 flex gap-3 rounded-3xl border border-border bg-surface p-5 sm:gap-4 sm:p-6">
          <span className="grid size-10 shrink-0 place-items-center rounded-xl bg-brand-soft text-brand"><ArrowUpRight className="size-5" aria-hidden /></span>
          <div className="min-w-0">
            <h2 className="text-lg font-bold">{t.instructions}</h2>
            <p className="mt-1 text-sm leading-relaxed text-muted sm:text-base">{t.install} {t.keep}</p>
          </div>
        </section>}
      </div>
    </main>
  );
}
