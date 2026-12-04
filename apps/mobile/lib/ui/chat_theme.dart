import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/prefs.dart';
import 'theme.dart';

typedef ChatColors = ({Color wallpaper, Color bubble, Color ink});

enum ChatThemePreset {
  gold(
    'টকি গোল্ড',
    'Talkie Gold',
    0xffeceef6,
    0xfffbbf24,
    0xff0a1217,
    0xff4d3a12,
    0xff2a1700,
    0xfffdf2d8,
  ),
  sage(
    'সেইজ',
    'Soft Sage',
    0xffe5ece2,
    0xffc5edbd,
    0xff14221e,
    0xff225341,
    0xff163526,
    0xffe9fff1,
  ),
  sand(
    'বালুকাবেলা',
    'Warm Sand',
    0xfff2e9de,
    0xffefdbb4,
    0xff261f1b,
    0xff5a412d,
    0xff3e2b1d,
    0xfffff0de,
  ),
  ocean(
    'নীল সন্ধ্যা',
    'Blue Hour',
    0xffe3edf9,
    0xffc5dafa,
    0xff122032,
    0xff244771,
    0xff172b4d,
    0xffe7f2ff,
  ),
  rose(
    'গোলাপি গোধূলি',
    'Rose Dusk',
    0xfffaeaf0,
    0xfff2c9da,
    0xff2a1b26,
    0xff663751,
    0xff4e1e36,
    0xffffecf5,
  );

  const ChatThemePreset(
    this.bn,
    this.en,
    this.lightPaper,
    this.lightBubble,
    this.darkPaper,
    this.darkBubble,
    this.lightInk,
    this.darkInk,
  );
  final String bn, en;
  final int lightPaper, lightBubble, darkPaper, darkBubble, lightInk, darkInk;

  static ChatThemePreset resolve(String? name) =>
      values.firstWhere((preset) => preset.name == name, orElse: () => gold);

  ChatColors colors(Brightness brightness) => brightness == Brightness.dark
      ? (
          wallpaper: Color(darkPaper),
          bubble: Color(darkBubble),
          ink: Color(darkInk),
        )
      : (
          wallpaper: Color(lightPaper),
          bubble: Color(lightBubble),
          ink: Color(lightInk),
        );
}

class ChatThemeScope extends InheritedWidget {
  const ChatThemeScope({super.key, required this.colors, required super.child});
  final ChatColors colors;

  static ChatColors of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatThemeScope>()?.colors ??
      ChatThemePreset.gold.colors(Theme.of(context).brightness);

  @override
  bool updateShouldNotify(ChatThemeScope oldWidget) =>
      oldWidget.colors != colors;
}

Future<void> showChatThemePicker(
  BuildContext context,
  String user, {
  String? conversation,
}) async {
  final prefs = context.read<Prefs>();
  final current = prefs.chatTheme(user, conversation);
  final inherited = ChatThemePreset.resolve(prefs.chatTheme(user));
  final t = prefs.t;
  final chosen = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      final brightness = Theme.of(sheet).brightness;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * .72,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
            children: [
              Text(
                conversation == null
                    ? t('ডিফল্ট চ্যাট থিম', 'Default chat theme')
                    : t('চ্যাট থিম', 'Chat theme'),
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              if (conversation != null)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: Text(
                    t('ডিফল্ট থিম ব্যবহার করুন', 'Use default theme'),
                  ),
                  trailing: current == null ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(sheet, 'default'),
                ),
              for (final preset in ChatThemePreset.values)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  leading: _ChatSwatch(preset.colors(brightness)),
                  title: Text(t(preset.bn, preset.en)),
                  trailing:
                      (conversation == null
                          ? inherited == preset
                          : current == preset.name)
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(sheet, preset.name),
                ),
            ],
          ),
        ),
      );
    },
  );
  if (chosen != null) {
    await prefs.setChatTheme(
      user,
      conversation,
      chosen == 'default' ? null : chosen,
    );
  }
}

class _ChatSwatch extends StatelessWidget {
  const _ChatSwatch(this.colors);
  final ChatColors colors;

  @override
  Widget build(BuildContext context) => Container(
    width: 64,
    height: 44,
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: colors.wallpaper,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: _pill(context.palette.surface, 20),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: _pill(colors.bubble, 28),
        ),
      ],
    ),
  );

  Widget _pill(Color color, double width) => Container(
    width: width,
    height: 8,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(6),
    ),
  );
}
