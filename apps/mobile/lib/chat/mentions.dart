import 'models.dart';

Map<String, String?> mentionAliases(Iterable<Profile> people) {
  final aliases = <String, String?>{'all': 'all'};
  for (final person in people) {
    for (final name in [person.nickname, person.displayName]) {
      final key = name?.trim().toLowerCase();
      if (key == null || key.isEmpty || key == 'all') continue;
      aliases[key] = !aliases.containsKey(key) || aliases[key] == person.id ? person.id : null;
    }
  }
  for (final person in people) {
    final key = person.username.trim().toLowerCase();
    if (key.isNotEmpty && key != 'all') aliases[key] = person.id;
  }
  return aliases;
}

String mentionLabel(Profile profile, Map<String, String?> aliases) {
  final name = profile.nickname?.trim().isNotEmpty == true ? profile.nickname!.trim() : profile.displayName.trim();
  if (name.isNotEmpty && aliases[name.toLowerCase()] == profile.id) return name;
  final username = profile.username.trim();
  return username.isNotEmpty && aliases[username.toLowerCase()] == profile.id ? username : '';
}

class ChatMention {
  const ChatMention(this.start, this.end, this.userId);
  final int start, end;
  final String userId;
  Json toJson() => {'start': start, 'end': end, 'userId': userId};
}

List<ChatMention> findMentions(String text, Map<String, String?> aliases) {
  if (!text.contains('@') || aliases.isEmpty) return const [];
  final names = aliases.keys.toList()..sort((a, b) => b.length.compareTo(a.length));
  final alternatives = names.map(RegExp.escape).join('|');
  const word = r'[\p{L}\p{M}\p{N}_@\u200c\u200d]';
  final pattern = RegExp(r'https?://[^\s]+|' '(?<!$word)@($alternatives)(?!$word)',
    caseSensitive: false, unicode: true);
  return [
    for (final match in pattern.allMatches(text))
      if (aliases[match[1]?.toLowerCase()] case final userId?) ChatMention(match.start, match.end, userId),
  ];
}

final _target = RegExp(r'^(?:all|[1-9]\d{0,19})$');

List<ChatMention>? readMentions(String text, Object? value) {
  if (value is! List) return null;
  final mentions = <ChatMention>[];
  var previous = 0;
  for (final part in value.take(256)) {
    if (part is! Map) continue;
    final start = part['start'], end = part['end'], target = part['userId'];
    if (start is! int || end is! int || target is! String || !_target.hasMatch(target) ||
        start < previous || end <= start + 1 || end > text.length || text[start] != '@') {
      continue;
    }
    mentions.add(ChatMention(start, end, target));
    previous = end;
  }
  return mentions;
}
