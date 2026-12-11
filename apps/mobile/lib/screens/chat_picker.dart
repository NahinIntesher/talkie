import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'empty_state.dart';

/// Pick one or more chats to send something to, as WhatsApp's "Send to…" / "Forward to…":
/// search, recent chats first, tap to select, the chosen ones on a strip, one send button.
Future<List<Conversation>?> pickChats(BuildContext context, {required String title, String? preview, int limit = 5,
    bool sendableOnly = false, bool filePreview = false}) {
  return showModalBottomSheet<List<Conversation>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.palette.bg,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (_) => _ChatPicker(title: title, preview: preview, limit: limit, sendableOnly: sendableOnly, filePreview: filePreview),
  );
}

class _ChatPicker extends StatefulWidget {
  const _ChatPicker({required this.title, this.preview, required this.limit, required this.sendableOnly, required this.filePreview});
  final String title;
  final String? preview;
  final int limit;
  final bool sendableOnly;
  final bool filePreview;
  @override
  State<_ChatPicker> createState() => _ChatPickerState();
}

class _ChatPickerState extends State<_ChatPicker> {
  final query = TextEditingController();
  final chosen = <Conversation>[];

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  void toggle(Conversation c, String Function(String, String) t) {
    setState(() {
      if (chosen.any((x) => x.id == c.id)) {
        chosen.removeWhere((x) => x.id == c.id);
      } else if (chosen.length < widget.limit) {
        chosen.add(c);
      } else {
        showMessage(context, t('একবারে ${widget.limit}টি চ্যাট পর্যন্ত বাছাই করা যায়', 'You can pick up to ${widget.limit} chats at once'));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.read<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final you = t('আপনি', 'You');
    final needle = query.text.trim().toLowerCase();
    final all = chat.ordered().where((c) => c.active && (!widget.sendableOnly || chat.canSendTo(c))).toList();
    final list = needle.isEmpty ? all : all.where((c) => chat.titleOf(c, you: you).toLowerCase().contains(needle)).toList();
    return FractionallySizedBox(
      heightFactor: 0.88,
      child: Column(children: [
        const SizedBox(height: 10),
        Container(width: 38, height: 4, decoration: BoxDecoration(color: p.border, borderRadius: BorderRadius.circular(9))),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
          child: Row(children: [
            Expanded(child: Text(widget.title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: p.text))),
            IconButton(tooltip: t('বন্ধ করুন', 'Close'), icon: Icon(LucideIcons.x, color: p.muted), onPressed: () => Navigator.pop(context)),
          ]),
        ),
        if (widget.preview != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: p.brandSoft, borderRadius: BorderRadius.circular(12)),
                child: Icon(widget.filePreview ? LucideIcons.paperclip : LucideIcons.link2, size: 18, color: p.brand),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(widget.preview!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontWeight: FontWeight.w600, height: 1.3))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: query,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: t('খুঁজুন', 'Search'),
              prefixIcon: Icon(LucideIcons.search, size: 18, color: p.muted),
              filled: true,
              fillColor: p.surface2,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? EmptyState(kind: EmptyKind.search, title: needle.isEmpty ? t('কোনো চ্যাট নেই', 'No chats yet') : t('কোনো চ্যাট মেলেনি', 'No chats found'))
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final c = list[i];
                    final on = chosen.any((x) => x.id == c.id);
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
                      leading: Stack(clipBehavior: Clip.none, children: [
                        Avatar(name: chat.titleOf(c, you: you), url: chat.avatarOf(c), size: 46, group: c.isGroup && chat.avatarOf(c) == null),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: AnimatedScale(
                            scale: on ? 1 : 0,
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOutBack,
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(color: p.brand, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 2)),
                              child: Icon(LucideIcons.check, size: 12, color: Palette.onBrand),
                            ),
                          ),
                        ),
                      ]),
                      title: Text(chat.titleOf(c, you: you), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
                      subtitle: c.isGroup ? Text(t('গ্রুপ', 'Group'), style: TextStyle(color: p.subtle, fontSize: 12.5)) : null,
                      onTap: () => toggle(c, t),
                    );
                  },
                ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: chosen.isEmpty
              ? const SizedBox(width: double.infinity)
              : Container(
                  padding: EdgeInsets.fromLTRB(18, 12, 14, 12 + MediaQuery.paddingOf(context).bottom),
                  decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border))),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        chosen.map((c) => chat.titleOf(c, you: you)).join(', '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.muted, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FloatingActionButton(
                      heroTag: null,
                      elevation: 0,
                      backgroundColor: p.brand,
                      foregroundColor: Palette.onBrand,
                      tooltip: t('পাঠান', 'Send'),
                      onPressed: () => Navigator.pop(context, List<Conversation>.of(chosen)),
                      child: const Icon(LucideIcons.sendHorizontal),
                    ),
                  ]),
                ),
        ),
      ]),
    );
  }
}
