import { expect, it } from 'vitest';
import { findMentions, mentionAliases, mentionLabel, readMentions } from '../packages/contracts/src/mentions.ts';

it('resolves whole group mentions by id, keeps Bangla spans, and skips URL and email text', () => {
  const aliases = mentionAliases([
    { id: '8', displayName: 'আরিফ রহমান', username: 'arif' },
    { id: '9', displayName: 'Rafi', username: 'rafi' },
  ]);
  const text = '📌 (@আরিফ রহমান) @all! @allies arif@rafi.net https://example.org/@rafi @rafi';
  const spans = findMentions(text, aliases);
  expect(spans.map((span) => [text.slice(span.start, span.end), span.userId])).toEqual([
    ['@আরিফ রহমান', '8'], ['@all', 'all'], ['@rafi', '9'],
  ]);
  expect(readMentions(text, spans)).toEqual(spans);
});

it('uses the unique account handle when multiple people share a display name', () => {
  const first = { id: '8', displayName: 'Nadia', username: 'nadia.one' };
  const second = { id: '9', displayName: 'Nadia', username: 'nadia.two' };
  const aliases = mentionAliases([first, second]);
  expect(findMentions('@Nadia', aliases)).toEqual([]);
  expect(mentionLabel(first, aliases)).toBe('nadia.one');
  expect(findMentions('@nadia.two', aliases)).toEqual([{ start: 0, end: 10, userId: '9' }]);
});
