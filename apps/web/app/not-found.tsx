import Link from 'next/link';
import { LogoMark } from '@/components/ui/primitives';

/** Unknown address: a clear page with a way back instead of the framework default. */
export default function NotFound() {
  return (
    <main className="grid min-h-dvh place-items-center bg-bg px-6 text-center">
      <div className="flex max-w-sm flex-col items-center gap-4">
        <LogoMark size={56} />
        <p className="text-6xl font-extrabold text-brand">404</p>
        <h1 className="text-2xl font-extrabold text-text">Page not found</h1>
        <p className="-mt-2 text-muted">পেজটি পাওয়া যায়নি</p>
        <Link href="/" className="bg-brand-gradient mt-2 inline-flex h-11 items-center rounded-2xl px-6 font-semibold text-on-brand">Talkie</Link>
      </div>
    </main>
  );
}
