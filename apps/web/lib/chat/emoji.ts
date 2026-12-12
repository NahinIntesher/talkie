const pictograph = String.raw`\p{Extended_Pictographic}\uFE0F?\p{Emoji_Modifier}?`;
const emoji = new RegExp(
  String.raw`[#*0-9]\uFE0F?\u20E3|\p{Regional_Indicator}{2}|${pictograph}(?:\u200d${pictograph})+|`
  + String.raw`(?:\p{Extended_Pictographic}\uFE0F|(?!\p{Emoji_Modifier}|\p{Regional_Indicator})\p{Emoji_Presentation})`
  + String.raw`\p{Emoji_Modifier}?(?:[\u{e0020}-\u{e007e}]+\u{e007f})?`, 'gu',
);

export function emojiOnlyCount(text: string): number {
  let end = 0, count = 0;
  for (const match of text.matchAll(emoji)) {
    if (text.slice(end, match.index).trim()) return 0;
    end = match.index + match[0].length;
    count++;
  }
  return text.slice(end).trim() ? 0 : count;
}
