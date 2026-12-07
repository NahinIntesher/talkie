import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'emoji_data.dart';
import 'theme.dart';

/// A keyboard-sized emoji panel for the composer: recent picks first, then the system keyboard's sections, flags included.
class EmojiPanel extends StatefulWidget {
  const EmojiPanel({super.key, required this.onPick, required this.onBackspace});
  final ValueChanged<String> onPick;
  final VoidCallback onBackspace;

  @override
  State<EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends State<EmojiPanel> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'talkie.emoji.recent';
  static List<String>? _recent;

  static const _icons = <String, IconData>{
    'smileys': LucideIcons.smile,
    'animals': LucideIcons.dog,
    'food': LucideIcons.pizza,
    'activity': LucideIcons.volleyball,
    'travel': LucideIcons.car,
    'objects': LucideIcons.lightbulb,
    'symbols': LucideIcons.heart,
    'flags': LucideIcons.flag,
  };

  late int tab = (_recent?.isNotEmpty ?? false) ? 0 : 1;

  @override
  void initState() {
    super.initState();
    if (_recent == null) {
      unawaited(_storage.read(key: _key).then((raw) {
        _recent = raw == null || raw.isEmpty ? <String>[] : raw.split('\u0001');
        if (mounted && _recent!.isNotEmpty && tab == 1) setState(() => tab = 0);
      }).catchError((_) {
        _recent = <String>[];
      }));
    }
  }

  void _pick(String emoji) {
    widget.onPick(emoji);
    final list = [emoji, ...?_recent?.where((e) => e != emoji)];
    _recent = list.take(32).toList();
    unawaited(_storage.write(key: _key, value: _recent!.join('\u0001')).catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final emojis = tab == 0 ? (_recent ?? const <String>[]) : emojiGroups[tab - 1].$2;
    final tabs = [LucideIcons.clock, for (final g in emojiGroups) _icons[g.$1] ?? LucideIcons.smile];
    return Container(
      height: (MediaQuery.sizeOf(context).height * .4).clamp(0, 300).toDouble(),
      color: p.surface,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 4, 2),
          child: Row(children: [
            for (var i = 0; i < tabs.length; i++)
              Expanded(
                child: Center(
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
                    onPressed: () => setState(() => tab = i),
                    icon: Icon(tabs[i], size: 19, color: tab == i ? p.brand : p.subtle),
                    style: IconButton.styleFrom(backgroundColor: tab == i ? p.brandSoft : Colors.transparent),
                  ),
                ),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: widget.onBackspace,
              icon: Icon(LucideIcons.delete, size: 20, color: p.muted),
            ),
          ]),
        ),
        Divider(height: 1, color: p.border),
        Expanded(
          child: emojis.isEmpty
              ? Center(child: Icon(LucideIcons.clock, size: 34, color: p.subtle))
              : GridView.builder(
                  key: PageStorageKey('emoji-$tab'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 46),
                  itemCount: emojis.length,
                  itemBuilder: (_, i) => InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _pick(emojis[i]),
                    child: Center(child: Text(emojis[i], style: const TextStyle(fontSize: 27))),
                  ),
                ),
        ),
      ]),
    );
  }
}
