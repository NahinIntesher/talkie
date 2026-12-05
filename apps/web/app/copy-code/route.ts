import { createHash } from 'node:crypto';
import { OTP_LENGTH } from '@talkie/contracts';

const copy = {
  en: {
    title: 'Copy your sign-in code',
    label: 'Sign-in code',
    button: 'Copy code',
    copied: 'Copied. Return to Talkie and paste the code.',
    manual: 'Press and hold the code, then choose Copy.',
    noCode: 'Go back to your Talkie email and copy the code from there.',
  },
  bn: {
    title: 'সাইন-ইন কোড কপি করুন',
    label: 'সাইন-ইন কোড',
    button: 'কোড কপি করুন',
    copied: 'কোড কপি হয়েছে। Talkie-তে ফিরে পেস্ট করুন।',
    manual: 'কোডটি চেপে ধরে কপি করুন।',
    noCode: 'Talkie-এর ইমেইলে ফিরে কোডটি সেখান থেকে কপি করুন।',
  },
} as const;

// The page runs without the app shell, storage, or client bundles.
const script = `(() => {
  const code = location.hash.slice(1);
  if (location.hash) history.replaceState(null, '', location.pathname + location.search);
  if (!/^\\d{${OTP_LENGTH}}$/.test(code)) return;
  const controls = document.getElementById('controls');
  const field = document.getElementById('code');
  const button = document.getElementById('copy');
  const status = document.getElementById('status');
  field.value = code;
  controls.hidden = false;
  document.getElementById('missing').hidden = true;
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(code);
      status.textContent = status.dataset.copied;
    } catch {
      field.focus();
      field.select();
      status.textContent = status.dataset.manual;
    }
  });
})();`;
const scriptHash = createHash('sha256').update(script).digest('base64');

export function GET(request: Request) {
  const locale = new URL(request.url).searchParams.get('lang') === 'bn' ? 'bn' : 'en';
  const t = copy[locale];
  return new Response(`<!doctype html>
<html lang="${locale}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="icon" href="/icon-192.png">
<title>${t.title} | Talkie</title>
<style>
  :root { color-scheme:light dark; font-family:system-ui,sans-serif; background:#fff7ed; color:#2b1a0f; }
  body { margin:0; }
  main { box-sizing:border-box; width:min(440px,calc(100% - 32px)); margin:clamp(24px,12vh,100px) auto; padding:clamp(22px,6vw,36px); background:#fff; border:1px solid #efd8c1; border-radius:24px; }
  .brand { display:flex; align-items:center; gap:10px; font-weight:750; font-size:20px; }
  img { border-radius:10px; }
  h1 { margin:22px 0 18px; font-size:clamp(23px,6vw,28px); line-height:1.25; }
  input,button { box-sizing:border-box; width:100%; border:1px solid #daaa63; border-radius:12px; color:#2b1a0f; }
  input { background:#ffedc4; padding:15px 9px; text-align:center; font:700 34px/1.2 ui-monospace,monospace; letter-spacing:5px; }
  button { margin-top:12px; min-height:46px; background:#ffc45c; font:700 15px/1.4 system-ui,sans-serif; cursor:pointer; }
  button:hover { background:#ffb941; }
  button:focus-visible,input:focus-visible { outline:2px solid #a05027; outline-offset:3px; }
  p { color:#644a36; font-size:14px; line-height:1.55; }
  p:empty { margin:0; }
  @media (prefers-color-scheme:dark) {
    :root { background:#1b1510; color:#fff3e5; }
    main { background:#291f17; border-color:#56402e; }
    input { background:#4a2d17; color:#ffcc6d; border-color:#84532a; }
    p { color:#e5cdb7; }
    button:focus-visible,input:focus-visible { outline-color:#ffcc6d; }
  }
</style>
</head>
<body>
<main>
  <div class="brand"><img src="/icon-192.png" alt="" width="40" height="40">Talkie</div>
  <h1>${t.title}</h1>
  <p id="missing">${t.noCode}</p>
  <div id="controls" hidden>
    <input id="code" aria-label="${t.label}" type="text" dir="ltr" inputmode="none" autocomplete="off" readonly>
    <button id="copy" type="button">${t.button}</button>
    <p id="status" role="status" data-copied="${t.copied}" data-manual="${t.manual}"></p>
  </div>
</main>
<script>${script}</script>
</body></html>`, {
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
      'Referrer-Policy': 'no-referrer',
      'X-Robots-Tag': 'noindex, nofollow',
      'Content-Security-Policy': `default-src 'none'; script-src 'sha256-${scriptHash}'; style-src 'unsafe-inline'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
    },
  });
}
