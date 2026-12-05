import { createHash } from 'node:crypto';
import { expect, test } from 'vitest';
import { GET } from '../apps/web/app/copy-code/route.ts';
import { otpEmail } from '../services/notify/src/email.ts';

test('the email ships a localized copy link with the code in its fragment', () => {
  const code = '038417';
  for (const locale of ['en', 'bn'] as const) {
    const mail = otpEmail(code, locale, 'https://talkie.example');
    const href = mail.html.match(/href="([^"]+)"/)?.[1];
    expect(href).toBe(`https://talkie.example/copy-code?lang=${locale}#${code}`);
    expect(mail.html).toContain(`>${code}</code>`);
    expect(mail.text.split('\n')).toContain(code);
  }
});

test('the copy page never echoes a code from the request and has a pinned script', async () => {
  const code = '038417';
  const result = GET(new Request(`https://talkie.example/copy-code?lang=bn&code=${code}`));
  const html = await result.text();
  const script = html.match(/<script>([\s\S]+)<\/script>/)?.[1] ?? '';
  const hash = createHash('sha256').update(script).digest('base64');

  expect(html).toContain('lang="bn"');
  expect(html).not.toContain(code);
  expect(script).toContain('location.hash');
  expect(result.headers.get('cache-control')).toBe('no-store');
  expect(result.headers.get('content-security-policy')).toContain(`script-src 'sha256-${hash}'`);
});
