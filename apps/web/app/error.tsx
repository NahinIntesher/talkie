'use client';

import { useEffect } from 'react';
import Link from 'next/link';
import { RefreshCcw } from 'lucide-react';
import { Button, LogoMark } from '@/components/ui/primitives';
import { useI18n } from '@/lib/i18n';
import { reportError } from '@/lib/report-error';

/** Shown when a page breaks: say so plainly and offer a way back. */
export default function PageError({ error, retry }: { error: unknown; retry: () => void }) {
  const { locale } = useI18n();
  const bn = locale === 'bn';
  useEffect(() => reportError(error), [error]);
  return (
    <main className="grid min-h-dvh place-items-center bg-bg px-6 text-center">
      <div className="flex max-w-sm flex-col items-center gap-4">
        <LogoMark size={56} />
        <h1 className="text-2xl font-extrabold text-text">{bn ? 'কিছু একটা গোলমাল হয়েছে' : 'Something went wrong'}</h1>
        <p className="text-muted">{bn ? 'পেজটি খোলা যায়নি। আবার চেষ্টা করুন।' : 'This page could not be shown. Try again.'}</p>
        <div className="mt-2 flex flex-wrap justify-center gap-2">
          <Button onClick={retry} leading={<RefreshCcw className="size-4" aria-hidden />}>{bn ? 'আবার চেষ্টা' : 'Try again'}</Button>
          <Link href="/app" className="inline-flex h-11 items-center rounded-2xl bg-surface-2 px-5 font-semibold text-text hover:bg-surface-3">{bn ? 'চ্যাটে ফিরুন' : 'Back to chats'}</Link>
        </div>
      </div>
    </main>
  );
}
