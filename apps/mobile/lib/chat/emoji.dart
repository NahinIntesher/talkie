const _pictograph = r'\p{Extended_Pictographic}\uFE0F?\p{Emoji_Modifier}?';
final _emoji = RegExp(
  r'[#*0-9]\uFE0F?\u20E3|\p{Regional_Indicator}{2}|'
  '$_pictograph(?:\u200d$_pictograph)+|'
  r'(?:\p{Extended_Pictographic}\uFE0F|(?!\p{Emoji_Modifier}|\p{Regional_Indicator})\p{Emoji_Presentation})'
  r'\p{Emoji_Modifier}?(?:[\u{e0020}-\u{e007e}]+\u{e007f})?',
  unicode: true,
);

/// Counts emoji in an emoji-only message, ignoring the spaces between them.
int emojiOnlyCount(String text) {
  var end = 0;
  var count = 0;
  for (final match in _emoji.allMatches(text)) {
    if (text.substring(end, match.start).trim().isNotEmpty) return 0;
    end = match.end;
    count++;
  }
  return text.substring(end).trim().isEmpty ? count : 0;
}
