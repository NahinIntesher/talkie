import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'empty_state.dart';
import 'thread.dart';

/// Every message you starred, newest first, with the chat it came from. Tapping one opens the chat at it.
class StarredScreen extends StatefulWidget {
  const StarredScreen({super.key});

  @override
  State<StarredScreen> createState() => _StarredScreenState();
}

class _StarredScreenState extends State<StarredScreen> {
  List<ChatMessage>? messages;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => failed = false);
    try {
      final list = await context.read<Chat>().starredMessages();
      if (mounted) setState(() => messages = list);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _unstar(ChatMessage m) async {
    setState(() => messages?.removeWhere((x) => x.id == m.id));
    try {
      await context.read<Chat>().star(m.conversationId, m.id, false);
    } catch (_) {
      if (mounted) _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final p = context.palette;
    final t = prefs.t;
    final list = messages;
    return Scaffold(
      appBar: AppBar(title: Text(t('তারকাচিহ্নিত বার্তা', 'Starred messages'))),
      body: failed
          ? EmptyState(
              kind: EmptyKind.search,
              title: t('লোড করা যায়নি', 'Couldn’t load'),
              action: FilledButton(onPressed: _load, child: Text(t('আবার চেষ্টা করুন', 'Try again'))),
            )
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? EmptyState(
                      kind: EmptyKind.chat,
                      title: t('কোনো তারকাচিহ্নিত বার্তা নেই', 'No starred messages'),
                      subtitle: t('যেকোনো বার্তা চেপে ধরে তারকা দিন', 'Long-press any message to star it'),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final m = list[i];
                          final c = chat.conversations[m.conversationId];
                          final you = t('আপনি', 'You');
                          final where = c == null ? '' : chat.titleOf(c, fallback: t('চ্যাট', 'Chat'), you: you);
                          final who = chat.nameOf(m.senderId, you: you);
                          return Material(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(20),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => ThreadScreen(conversationId: m.conversationId, focusMessageId: m.id),
                              )),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Avatar(name: who, url: chat.profiles[m.senderId]?.avatarUrl, size: 40),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Row(children: [
                                        Flexible(
                                          child: Text(
                                            where.isEmpty || c?.isGroup != true && who != you ? who : '$who • $where',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontWeight: FontWeight.w800, color: p.text, fontSize: 14.5),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(listTime(m.time, prefs), style: TextStyle(fontSize: 12, color: p.subtle, fontWeight: FontWeight.w600)),
                                      ]),
                                      const SizedBox(height: 4),
                                      Text(preview(m, chat, prefs), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 14, height: 1.35)),
                                    ]),
                                  ),
                                  IconButton(
                                    tooltip: t('তারকা সরান', 'Unstar'),
                                    onPressed: () => _unstar(m),
                                    icon: Icon(LucideIcons.star, size: 19, color: p.brand),
                                  ),
                                ]),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}
