import type { NextConfig } from 'next';

// In development the browser talks to each service through these rewrites (same origin, like Nginx in production).
const services: Record<string, number> = { auth: 4101, users: 4102, chat: 4103, media: 4105, meet: 4106, notify: 4107, admin: 4108 };

const dev = process.env.NODE_ENV !== 'production';
const videoOrigins = ['https://www.facebook.com', 'https://www.tiktok.com', 'https://www.youtube-nocookie.com', 'https://www.instagram.com', 'https://player.vimeo.com'];

/**
 * What a page may load. Scripts only from Talkie itself (plus the background-blur model's loader on jsDelivr),
 * no plugins, no framing by other sites. Media, calls and push talk to their own hosts over HTTPS/WSS.
 */
const contentSecurityPolicy = [
  "default-src 'self'",
  `script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' https://cdn.jsdelivr.net${dev ? " 'unsafe-eval'" : ''}`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob: https:",
  "media-src 'self' data: blob: https:",
  "font-src 'self' data:",
  `connect-src 'self' https: wss: data: blob:${dev ? ' ws:' : ''}`,
  "worker-src 'self' blob:",
  "manifest-src 'self'",
  `frame-src ${videoOrigins.join(' ')}`,
  "frame-ancestors 'none'",
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'self'",
].join('; ');

const config: NextConfig = {
  output: 'standalone',
  reactStrictMode: true,
  poweredByHeader: false,
  transpilePackages: ['@talkie/contracts', '@talkie/e2ee'],
  experimental: {
    optimizePackageImports: ['lucide-react', 'motion'],
    // NEXT_BUILD_CPUS=2 keeps build memory low on small machines (the cPanel build sets it).
    ...(process.env.NEXT_BUILD_CPUS ? { cpus: Number(process.env.NEXT_BUILD_CPUS) } : {}),
  },
  async rewrites() {
    if (process.env.NODE_ENV === 'production') return [];
    return Object.entries(services).map(([name, port]) => ({
      source: `/api/${name}/:path*`,
      destination: `http://127.0.0.1:${port}/${name}/:path*`,
    }));
  },
  async headers() {
    return [
      {
        source: '/:path*',
        headers: [
          { key: 'X-Content-Type-Options', value: 'nosniff' },
          { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
          { key: 'Content-Security-Policy', value: contentSecurityPolicy },
          { key: 'X-Frame-Options', value: 'DENY' },
          { key: 'Permissions-Policy', value: `camera=(self), microphone=(self), display-capture=(self), geolocation=(self), fullscreen=(self ${videoOrigins.map((origin) => `"${origin}"`).join(' ')}), autoplay=(self), payment=(), usb=()` },
          ...(dev ? [] : [{ key: 'Strict-Transport-Security', value: 'max-age=31536000' }]),
        ],
      },
    ];
  },
};

export default config;
