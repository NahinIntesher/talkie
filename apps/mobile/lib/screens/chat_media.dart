import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import 'attachments.dart';
import 'empty_state.dart';

final _links = RegExp(r'(https?:\/\/[^\s<>()]+[^\s<>().,!?;:])', caseSensitive: false);

/// WhatsApp's "Media, links and docs" for one chat: photos and videos in a grid, files, and every link,
/// newest first. Older messages load as you reach the end.
class ChatMediaScreen extends StatefulWidget {
  const ChatMediaScreen({super.key, required this.conversationId});
  final String conversationId;
  @override
  State<ChatMediaScreen> createState() => _ChatMediaScreenState();
}

class _ChatMediaScreenState extends State<ChatMediaScreen> {
  bool loading = false;

  Future<void> _more() async {
    final chat = context.read<Chat>();
    final thread = chat.threads[widget.conversationId];
    if (loading || thread == null || !thread.hasMore || thread.olderFailed) return;
    setState(() => loading = true);
    try {
      await chat.loadOlder(widget.conversationId);
    } catch (_) {
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final c = chat.conversations[widget.conversationId];
    final thread = chat.threads[widget.conversationId];
    final items = (thread?.items ?? const <ChatMessage>[]).reversed.where((m) => !m.deleted && m.unreadable == null).toList();
    final media = [
      for (final m in items)
        if (m.kind == 'image' || m.kind == 'video')
          for (final a in m.attachments)
            if ((a['key'] as String? ?? '').isNotEmpty) (message: m, attachment: a),
    ];
    final docs = items.where((m) => m.kind == 'document' && m.attachments.isNotEmpty).toList();
    final links = [
      for (final m in items)
        for (final match in _links.allMatches(m.text ?? '')) (message: m, url: match.group(0)!),
    ];
    final hasMore = thread != null && thread.hasMore && !thread.olderFailed;

    Widget more() => hasMore
        ? Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: loading
                  ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : OutlinedButton.icon(onPressed: _more, icon: const Icon(LucideIcons.history, size: 17), label: Text(t('আরও পুরোনো দেখুন', 'Load older'))),
            ),
          )
        : const SizedBox(height: 16);

    Widget empty(EmptyKind kind, String title) => ListView(children: [
          SizedBox(height: MediaQuery.sizeOf(context).height * 0.12),
          EmptyState(kind: kind, title: title),
          more(),
        ]);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(c == null ? '' : chat.titleOf(c, fallback: t('চ্যাট', 'Chat'), you: t('আপনি', 'You')), maxLines: 1, overflow: TextOverflow.ellipsis),
          bottom: TabBar(
            indicatorColor: p.brand,
            labelColor: p.brand,
            unselectedLabelColor: p.muted,
            labelStyle: const TextStyle(fontWeight: FontWeight.w800),
            indicatorSize: TabBarIndicatorSize.label,
            tabs: [
              Tab(text: t('মিডিয়া', 'Media')),
              Tab(text: t('ডকস', 'Docs')),
              Tab(text: t('লিংক', 'Links')),
            ],
          ),
        ),
        body: NotificationListener<ScrollEndNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 300) _more();
            return false;
          },
          child: TabBarView(children: [
            media.isEmpty
                ? empty(EmptyKind.media, t('কোনো ছবি বা ভিডিও নেই', 'No photos or videos'))
                : CustomScrollView(slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(3),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: MediaQuery.sizeOf(context).width >= 600 ? 180 : 130,
                          mainAxisSpacing: 3,
                          crossAxisSpacing: 3,
                        ),
                        itemCount: media.length,
                        itemBuilder: (_, i) => MediaThumb(message: media[i].message, attachment: media[i].attachment),
                      ),
                    ),
                    SliverToBoxAdapter(child: more()),
                  ]),
            docs.isEmpty
                ? empty(EmptyKind.search, t('কোনো ফাইল নেই', 'No documents'))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                    itemCount: docs.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => i == docs.length
                        ? more()
                        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Padding(
                              padding: const EdgeInsets.only(left: 4, bottom: 4),
                              child: Text('${chat.nameOf(docs[i].senderId, you: t('আপনি', 'You'))} · ${dayLabel(docs[i].time, prefs)}',
                                  style: TextStyle(color: p.subtle, fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
                              child: AttachmentView(message: docs[i], attachment: docs[i].attachments.first, mine: false),
                            ),
                          ]),
                  ),
            links.isEmpty
                ? empty(EmptyKind.link, t('কোনো লিংক নেই', 'No links'))
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: links.length + 1,
                    separatorBuilder: (_, i) => i == links.length - 1 ? const SizedBox.shrink() : Divider(height: 1, indent: 72, color: p.border),
                    itemBuilder: (_, i) {
                      if (i == links.length) return more();
                      final link = links[i];
                      final uri = Uri.tryParse(link.url);
                      return ListTile(
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(color: p.brandSoft, borderRadius: BorderRadius.circular(12)),
                          child: Icon(LucideIcons.link, size: 19, color: p.brand),
                        ),
                        title: Text(uri?.host ?? link.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, color: p.text)),
                        subtitle: Text(link.url, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.brand, fontSize: 12.5)),
                        trailing: Text(dayLabel(link.message.time, prefs), style: TextStyle(color: p.subtle, fontSize: 11.5, fontWeight: FontWeight.w600)),
                        onTap: uri == null ? null : () => launchUrl(uri, mode: LaunchMode.externalApplication),
                      );
                    },
                  ),
          ]),
        ),
      ),
    );
  }
}
