import type { Metadata, Viewport } from 'next';
import { cookies } from 'next/headers';
import { Anek_Bangla, Baloo_Da_2, Hind_Siliguri, Inter, Noto_Sans_Bengali, Noto_Serif_Bengali, Quicksand, Roboto, Source_Sans_3, Work_Sans } from 'next/font/google';
import { Providers } from './providers';
import { themeScript } from '@/lib/theme';
import './globals.css';

const quicksand = Quicksand({ subsets: ['latin'], variable: '--font-quicksand', preload: false });
const inter = Inter({ subsets: ['latin'], variable: '--font-inter', preload: false });
const roboto = Roboto({ subsets: ['latin'], variable: '--font-roboto', preload: false });
const workSans = Work_Sans({ subsets: ['latin'], variable: '--font-work-sans', preload: false });
const sourceSans = Source_Sans_3({ subsets: ['latin'], variable: '--font-source-sans', preload: false });
const baloo = Baloo_Da_2({ subsets: ['bengali'], variable: '--font-baloo', preload: false });
const hind = Hind_Siliguri({ subsets: ['bengali'], weight: ['400', '600', '700'], variable: '--font-hind', preload: false });
const notoSans = Noto_Sans_Bengali({ subsets: ['bengali'], variable: '--font-noto-sans-bn', preload: false });
const notoSerif = Noto_Serif_Bengali({ subsets: ['bengali'], variable: '--font-noto-serif-bn', preload: false });
const anek = Anek_Bangla({ subsets: ['bengali'], variable: '--font-anek', preload: false });

export const metadata: Metadata = {
  metadataBase: new URL('https://talkie.kodofact.com'),
  // Static pages show just "Talkie"; the app sets live names itself ("Nahin | Talkie", "Weekly sync | Talkie Meet").
  title: { default: 'Talkie', template: '%s | Talkie' },
  description: 'End-to-end encrypted messaging, voice and video calls, and beautiful meetings, on Android and the web.',
  applicationName: 'Talkie',
  icons: {
    icon: [{ url: '/icon.svg', type: 'image/svg+xml' }, { url: '/icon-192.png', sizes: '192x192', type: 'image/png' }],
    apple: '/apple-touch-icon.png',
  },
  openGraph: {
    title: 'Talkie', description: 'Private messaging, voice and video calls, and meetings.',
    type: 'website', siteName: 'Talkie',
    images: [{ url: '/talkie-og.png', width: 1200, height: 630, alt: 'Talkie · Private messaging, calls and meetings' }],
  },
  twitter: { card: 'summary_large_image', title: 'Talkie', description: 'Private messaging, calls and meetings.', images: ['/talkie-og.png'] },
};

export const viewport: Viewport = {
  width: 'device-width',
  initialScale: 1,
  viewportFit: 'cover',
  themeColor: [
    { media: '(prefers-color-scheme: light)', color: '#ffffff' },
    { media: '(prefers-color-scheme: dark)', color: '#0d1215' },
  ],
};

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const stored = (await cookies()).get('talkie_locale')?.value;
  const locale = stored === 'en' ? 'en' : 'bn';
  return (
    <html lang={locale} className={[quicksand, inter, roboto, workSans, sourceSans, baloo, hind, notoSans, notoSerif, anek].map((font) => font.variable).join(' ')} suppressHydrationWarning>
      <head>
        <script dangerouslySetInnerHTML={{ __html: themeScript }} />
      </head>
      <body className="font-sans antialiased">
        <Providers locale={locale}>{children}</Providers>
      </body>
    </html>
  );
}
