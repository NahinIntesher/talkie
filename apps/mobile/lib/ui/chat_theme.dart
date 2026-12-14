import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/prefs.dart';

typedef ChatColors = ({
  Color wallpaper,
  Color bubble,
  Color ink,
  Color meta,
  Color inset,
  Color incoming,
  String? doodle,
});

enum ChatThemePreset {
  gold(
    'টকি গোল্ড',
    'Talkie Gold',
    0xfff6efe6,
    0xffffbc00,
    0xff0c1114,
    0xff956c13,
    0xff1c1200,
    0xffffffff,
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
  ),
  citrus(
    'সাইট্রাস গ্রোভ',
    'Citrus Grove',
    0xffeff0df,
    0xfff6df9c,
    0xff1b211a,
    0xff66531c,
    0xff322404,
    0xfffff4d2,
  ),
  harbor(
    'হারবার স্লেট',
    'Harbor Slate',
    0xffe7eff2,
    0xffcde5e9,
    0xff172127,
    0xff28545e,
    0xff15353d,
    0xffe9fcff,
  ),
  plum(
    'প্লাম ইঙ্ক',
    'Plum Ink',
    0xffeee8f0,
    0xffead5f2,
    0xff221d28,
    0xff5e3b71,
    0xff342046,
    0xfffcf1ff,
  ),
  press(
    'পেপার প্রেস',
    'Paper Press',
    0xfff6ead8,
    0xff81451f,
    0xff211a18,
    0xff985328,
    0xfffff8ef,
    0xfffff8ef,
    doodle: true,
  ),
  river(
    'নদীর পথে',
    'River Walk',
    0xffe5eee9,
    0xff215b52,
    0xff142320,
    0xff2b6356,
    0xfff0fffa,
    0xfff0fffa,
    doodle: true,
  ),
  orchard(
    'বেরির বাগান',
    'Berry Orchard',
    0xfff5e6ea,
    0xff843a60,
    0xff281c26,
    0xff8a3c64,
    0xfffff4fa,
    0xfffff4fa,
    doodle: true,
  ),
  orbit(
    'রাতের কক্ষপথ',
    'Night Orbit',
    0xffe7e8f5,
    0xff494778,
    0xff1c1d2c,
    0xff514b87,
    0xfff9f5ff,
    0xfff9f5ff,
    doodle: true,
  );

  const ChatThemePreset(
    this.bn,
    this.en,
    this.lightPaper,
    this.lightBubble,
    this.darkPaper,
    this.darkBubble,
    this.lightInk,
    this.darkInk, {
    this.doodle = false,
  });
  final String bn, en;
  final int lightPaper, lightBubble, darkPaper, darkBubble, lightInk, darkInk;
  final bool doodle;

  static ChatThemePreset resolve(String? name) =>
      values.firstWhere((preset) => preset.name == name, orElse: () => gold);

  ChatColors colors(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final bubble = Color(dark ? darkBubble : lightBubble);
    final ink = Color(dark ? darkInk : lightInk);
    return (
      wallpaper: Color(dark ? darkPaper : lightPaper),
      bubble: bubble,
      ink: ink,
      meta: this == gold
          ? (dark ? Colors.white : const Color(0xff634020))
          : ink,
      inset: (this == gold && dark ? Colors.black : ink).withValues(alpha: .06),
      incoming: dark ? const Color(0xff282b2f) : Colors.white,
      doodle: this == gold
          ? (dark ? 'gold-dark' : 'gold-light')
          : (doodle ? name : null),
    );
  }
}

BoxDecoration chatWallpaper(ChatColors colors, {bool preview = false}) {
  final doodle = colors.doodle;
  final tileScale = doodle?.startsWith('gold-') == true ? 288 / 104 : 2.5;
  return BoxDecoration(
    color: colors.wallpaper,
    borderRadius: preview ? BorderRadius.circular(10) : null,
    image: doodle == null
        ? null
        : DecorationImage(
            image: AssetImage('assets/chat-wallpapers/$doodle.png'),
            repeat: ImageRepeat.repeat,
            alignment: Alignment.topLeft,
            scale: preview ? tileScale * 2 : tileScale,
            fit: BoxFit.none,
          ),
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
      final active = current == null ? inherited : ChatThemePreset.resolve(current);
      final colors = active.colors(brightness);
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
              Container(
                decoration: chatWallpaper(colors).copyWith(
                  borderRadius: BorderRadius.circular(18),
                ),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SampleBubble(t('আজ দেখা হবে?', 'See you today?'), colors.incoming),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _SampleBubble(t('হ্যাঁ, বিকেল পাঁচটায়', 'Yes, at 5 pm'), colors.bubble, colors.ink),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (conversation != null)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: Text(
                    t('ডিফল্ট থিম ব্যবহার করুন', 'Use default theme'),
                  ),
                  trailing: current == null ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(sheet, 'default'),
                ),
              for (final preset in ChatThemePreset.values) ...[
                if (preset == ChatThemePreset.press)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 14, 6, 6),
                    child: Semantics(
                      header: true,
                      child: Text(
                        t('ডুডল', 'Doodle'),
                        style: Theme.of(sheet).textTheme.titleSmall,
                      ),
                    ),
                  ),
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

class _SampleBubble extends StatelessWidget {
  const _SampleBubble(this.text, this.fill, [this.ink]);

  final String text;
  final Color fill;
  final Color? ink;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(14)),
    child: Text(text, style: TextStyle(color: ink)),
  );
}

class _ChatSwatch extends StatelessWidget {
  const _ChatSwatch(this.colors);
  final ChatColors colors;

  @override
  Widget build(BuildContext context) => Container(
    width: 64,
    height: 44,
    padding: const EdgeInsets.all(6),
    decoration: chatWallpaper(colors, preview: true),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: _pill(colors.incoming, 20),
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
