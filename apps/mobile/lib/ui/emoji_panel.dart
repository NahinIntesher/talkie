import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'theme.dart';

/// A keyboard-sized emoji panel for the composer, grouped by category.
class EmojiPanel extends StatefulWidget {
  const EmojiPanel({super.key, required this.onPick, required this.onBackspace});
  final ValueChanged<String> onPick;
  final VoidCallback onBackspace;

  @override
  State<EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends State<EmojiPanel> {
  int tab = 0;

  static const _groups = <(IconData, String)>[
    (LucideIcons.smile, '😀 😃 😄 😁 😆 😅 😂 🤣 🥲 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😙 😚 😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🥸 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🤗 🤔 🫣 🤭 🫢 🤫 🤥 😶 😐 😑 😬 🙄 😯 😦 😧 😮 😲 🥱 😴 🤤 😪 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕 🤑 🤠 😈 👿 🤡 👻 💀 👽 🤖 🎃 😺 😸 😹 😻 😼 😽 🙀 😿 😾'),
    (LucideIcons.hand, '👋 🤚 🖐 ✋ 🖖 👌 🤌 🤏 ✌️ 🤞 🫰 🤟 🤘 🤙 👈 👉 👆 🖕 👇 ☝️ 👍 👎 ✊ 👊 🤛 🤜 👏 🙌 🫶 👐 🤲 🤝 🙏 ✍️ 💅 🤳 💪 🦾 🦵 🦶 👂 👃 🧠 👀 👁 👅 👄 💋 👶 🧒 👦 👧 🧑 👱 👨 🧔 👩 🧓 👴 👵 🙍 🙎 🙅 🙆 💁 🙋 🧏 🙇 🤦 🤷 👮 🕵️ 💂 👷 🤴 👸 👳 👲 🧕 🤵 👰 🤰 🤱 👼 🎅 🦸 🦹 🧙 🧚 🧛 🧜 🧝 🚶 🏃 💃 🕺 👯 🧘 🛌 👭 👫 👬 💏 💑 👪'),
    (LucideIcons.heart, '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💟 ☮️ ✝️ ☪️ 🕉 ☸️ ✡️ 🔯 🕎 ☯️ ☦️ 🛐 ⭐ 🌟 ✨ ⚡ 🔥 💥 ☄️ 💫 💯 💢 💬 💭 🗯 ♨️ 💤 ✅ ☑️ ✔️ ❌ ❎ ➕ ➖ ➗ ✖️ ❓ ❔ ❕ ❗ 〰️ ⚠️ 🚫 ⛔ 🔞 📵 🔇 🔕 🎵 🎶 ➡️ ⬅️ ⬆️ ⬇️ 🔄 🆗 🆕 🆒 🆓 🔝'),
    (LucideIcons.dog, '🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🐤 🦆 🦅 🦉 🦇 🐺 🐗 🐴 🦄 🐝 🐛 🦋 🐌 🐞 🐜 🐢 🐍 🦎 🐙 🦑 🦀 🐡 🐠 🐟 🐬 🐳 🐋 🦈 🐊 🐅 🐆 🦓 🦍 🐘 🦛 🦏 🐪 🦒 🦘 🐃 🐂 🐄 🐎 🐖 🐏 🐑 🐐 🦌 🐕 🐈 🐓 🦃 🦚 🦜 🕊 🐇 🌵 🎄 🌲 🌳 🌴 🌱 🌿 ☘️ 🍀 🍃 🍂 🍁 🌾 🌺 🌻 🌹 🥀 🌷 🌼 🌸 💐 🍄 🌎 🌙 ☀️ ⛅ 🌧 ⛈ ❄️ ☃️ 🌈 🌊'),
    (LucideIcons.pizza, '🍏 🍎 🍐 🍊 🍋 🍌 🍉 🍇 🍓 🫐 🍈 🍒 🍑 🥭 🍍 🥥 🥝 🍅 🍆 🥑 🥦 🥬 🥒 🌶 🌽 🥕 🧄 🧅 🥔 🍠 🥐 🍞 🥖 🧀 🥚 🍳 🥞 🧇 🥓 🍗 🍖 🌭 🍔 🍟 🍕 🥪 🌮 🌯 🥗 🍝 🍜 🍲 🍛 🍣 🍱 🥟 🍤 🍙 🍚 🍘 🍥 🥮 🍢 🍡 🍧 🍨 🍦 🥧 🧁 🍰 🎂 🍮 🍭 🍬 🍫 🍿 🍩 🍪 🥜 🍯 🥛 ☕ 🍵 🧃 🥤 🧋 🍺 🍻 🥂 🍷 🍹 🍾'),
    (LucideIcons.volleyball, '⚽ 🏀 🏈 ⚾ 🎾 🏐 🏉 🎱 🏓 🏸 🏏 🥅 ⛳ 🏹 🎣 🥊 🥋 ⛸ 🎿 🏆 🥇 🥈 🥉 🏅 🎖 🎗 🎫 🎟 🎪 🎭 🎨 🎬 🎤 🎧 🎼 🎹 🥁 🎷 🎺 🎸 🎻 🎲 ♟ 🎯 🎳 🎮 🎰 🧩 🚗 🚕 🚌 🏎 🚓 🚑 🚒 🚲 🛵 🏍 ✈️ 🚀 🛸 🚁 ⛵ 🚤 🚢 🏠 🏡 🏢 🏥 🏦 🏫 🕌 🕍 ⛪ 🗼 🗽 🎡 🎢 🏖 🏝 ⛰ 🏕 🌅 🌄 🌃 🎉 🎊 🎈 🎁 🎀 📱 💻 ⌚ 📷 📞 💡 📚 ✏️ 📌 📎 🔑 🔒 💰 💳 ✉️ 📦'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final emojis = _groups[tab].$2.split(' ');
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      height: 290 + inset,
      padding: EdgeInsets.only(bottom: inset),
      color: p.surface,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
          child: Row(children: [
            for (var i = 0; i < _groups.length; i++)
              Expanded(
                child: IconButton(
                  onPressed: () => setState(() => tab = i),
                  icon: Icon(_groups[i].$1, size: 20, color: tab == i ? p.brand : p.subtle),
                  style: IconButton.styleFrom(backgroundColor: tab == i ? p.brandSoft : Colors.transparent),
                ),
              ),
            IconButton(onPressed: widget.onBackspace, icon: Icon(LucideIcons.delete, size: 20, color: p.muted)),
          ]),
        ),
        Expanded(
          child: GridView.builder(
            key: PageStorageKey(tab),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 46),
            itemCount: emojis.length,
            itemBuilder: (_, i) => InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => widget.onPick(emojis[i]),
              child: Center(child: Text(emojis[i], style: const TextStyle(fontSize: 27, fontFamily: null))),
            ),
          ),
        ),
      ]),
    );
  }
}
