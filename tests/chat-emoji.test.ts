import { expect, it } from 'vitest';
import { emojiOnlyCount } from '../apps/web/lib/chat/emoji.ts';

it('keeps punctuation and text at normal size while recognizing complete emoji sequences', () => {
  for (const text of ['.', '!', '#', '*', '9', '©', 'বাংলা 🙂', 'OK 👍', '🏽', '🇧', '  ']) {
    expect(emojiOnlyCount(text), text).toBe(0);
  }
  expect(emojiOnlyCount('👍🏽 ❤️ 👩‍💻')).toBe(3);
  expect(emojiOnlyCount('🇧🇩 #️⃣')).toBe(2);
  expect(emojiOnlyCount('🙂🙂🙂🙂')).toBe(4);
});
