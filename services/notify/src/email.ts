import type { Locale } from '@talkie/contracts';

const escape = (value: string) =>
  value.replace(/[&<>"']/g, (char) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]!);

const copy = {
  en: {
    subject: (code: string) => `${code} is your Talkie code`,
    heading: 'Your sign-in code',
    body: 'Enter this code in Talkie to finish signing in.',
    expires: 'Valid for 10 minutes',
    copyCode: 'Copy code',
    copyHint: 'Opens Talkie',
    ignore: "If you didn't ask for this code, you can ignore this email. Someone may have typed your address by mistake.",
    never: 'Talkie will never ask you to share this code.',
  },
  bn: {
    subject: (code: string) => `${code} আপনার Talkie কোড`,
    heading: 'আপনার সাইন-ইন কোড',
    body: 'সাইন-ইন শেষ করতে Talkie-তে এই কোডটি লিখুন।',
    expires: 'কোডটি ১০ মিনিট পর্যন্ত ব্যবহার করা যাবে',
    copyCode: 'কোড কপি করুন',
    copyHint: 'Talkie খুলবে',
    ignore: 'আপনি এই কোড না চাইলে ইমেইলটি উপেক্ষা করুন। হয়তো কেউ ভুল করে আপনার ঠিকানা লিখেছেন।',
    never: 'Talkie কখনো আপনাকে এই কোড কাউকে জানাতে বলবে না।',
  },
} as const;

/** Bilingual, dark-mode-friendly transactional email with a large, copyable code. */
export function otpEmail(code: string, locale: Locale, origin = 'https://talkie.kodofact.com') {
  const t = copy[locale];
  const digits = escape(code);
  const copyUrl = new URL('/copy-code', origin);
  copyUrl.searchParams.set('lang', locale);
  // The code is consumed by the browser. The HTTP request carries only the language.
  copyUrl.hash = encodeURIComponent(code);
  const html = `<!doctype html>
<html lang="${locale}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark">
<title>${escape(t.subject(code))}</title>
<style>
@media (max-width: 420px) {
  .outer { padding: 24px 12px !important; }
  .inset { padding-left: 22px !important; padding-right: 22px !important; }
  .heading { font-size: 25px !important; }
  .otp { font-size: 32px !important; letter-spacing: 5px !important; }
}
@media (prefers-color-scheme: dark) {
  .page { background-color: #1b1510 !important; }
  .card { background-color: #291f17 !important; border-color: #56402e !important; }
  .brandbar { background-color: #382618 !important; border-color: #56402e !important; }
  .title { color: #fff3e5 !important; }
  .copy { color: #e5cdb7 !important; }
  .panel { background-color: #4a2d17 !important; border-color: #84532a !important; }
  .otp { color: #ffcc6d !important; }
  .button, .button a { background-color: #ffc45c !important; color: #2b1a0f !important; }
  .rule { border-color: #56402e !important; }
}
</style></head>
<body class="page" style="margin:0;padding:0;background-color:#fff7ed;color:#2b1a0f">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#fff7ed" class="page" style="background-color:#fff7ed;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,'Noto Sans Bengali',Arial,sans-serif">
<tr><td align="center" class="outer" style="padding:44px 16px">
<!--[if mso]><table role="presentation" width="500" cellpadding="0" cellspacing="0" border="0"><tr><td><![endif]-->
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="#ffffff" class="card" style="max-width:500px;background-color:#ffffff;border:1px solid #efd8c1;border-radius:24px;border-spacing:0">
<tr><td class="brandbar inset" bgcolor="#ffda9c" style="padding:19px 32px;background-color:#ffda9c;border-radius:23px 23px 0 0;border-bottom:1px solid #f3d0a0">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
<td valign="middle"><img src="https://talkie.kodofact.com/icon-192.png" width="40" height="40" alt="" style="display:block;border:0;border-radius:11px"></td>
<td valign="middle" class="title" style="padding-left:12px;color:#2b1a0f;font-size:23px;font-weight:750;letter-spacing:-.3px">Talkie</td>
</tr></table>
</td></tr>
<tr><td class="inset" style="padding:30px 32px 28px">
<h1 class="title heading" style="margin:0 0 8px;color:#2b1a0f;font-size:29px;line-height:1.25;letter-spacing:-.35px">${t.heading}</h1>
<p class="copy" style="margin:0 0 22px;color:#644a36;font-size:15px;line-height:1.65">${t.body}</p>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>
<td align="center" bgcolor="#ffedc4" class="panel" style="padding:17px 12px;background-color:#ffedc4;border:1px solid #edc682;border-radius:15px">
<code class="otp" dir="ltr" style="color:#783a0a;font-size:42px;line-height:1.15;font-weight:700;letter-spacing:8px;white-space:nowrap;font-family:Consolas,'Courier New',monospace;-webkit-user-select:all;user-select:all">${digits}</code>
</td></tr></table>
<p class="copy" style="margin:9px 0 16px;text-align:center;color:#644a36;font-size:13px;line-height:1.6">${t.expires}</p>
<table role="presentation" align="center" cellpadding="0" cellspacing="0" border="0"><tr>
<td align="center" bgcolor="#ffc45c" class="button" style="background-color:#ffc45c;border:1px solid #d79027;border-radius:12px;mso-padding-alt:11px 25px">
<a href="${escape(copyUrl.href)}" style="display:inline-block;padding:11px 25px;color:#2b1a0f;font-size:15px;font-weight:700;line-height:22px;text-decoration:none;border-radius:12px">${t.copyCode}</a>
</td></tr></table>
<p class="copy" style="margin:6px 0 21px;text-align:center;color:#644a36;font-size:12px;line-height:1.55">${t.copyHint}</p>
<div class="rule" style="padding-top:16px;border-top:1px solid #f3dfc7">
<p class="title" style="margin:0 0 4px;color:#2b1a0f;font-size:13px;font-weight:700;line-height:1.6">${t.never}</p>
<p class="copy" style="margin:0;color:#644a36;font-size:13px;line-height:1.65">${t.ignore}</p>
</div>
</td></tr></table>
<!--[if mso]></td></tr></table><![endif]-->
<p class="copy" style="margin:17px 0 0;color:#745b46;font-size:12px;line-height:1.5">talkie.kodofact.com</p>
</td></tr></table></body></html>`;
  const text = `${t.heading}\n\n${code}\n\n${t.body} ${t.expires}.\n\n${t.never}\n${t.ignore}`;
  return { subject: t.subject(code), html, text };
}
