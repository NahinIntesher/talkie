import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'calls.dart';
import '../screens/empty_state.dart';

/// Call history.
class CallsScreen extends StatefulWidget {
  const CallsScreen({super.key});
  @override
  State<CallsScreen> createState() => _CallsScreenState();
}

class _CallsScreenState extends State<CallsScreen> with WidgetsBindingObserver {
  List<Json>? calls;
  late final void Function() stopUpdates;
  bool loadFailed = false;
  bool searching = false;
  bool missedOnly = false;
  final search = TextEditingController();

  Future<void> _callChat(BuildContext context, String id, bool video) async {
    final chat = context.read<Chat>();
    final callEngine = context.read<Calls>();
    final t = context.read<Prefs>().t;
    if (chat.conversations[id] == null && await chat.reload(id) == null) {
      if (context.mounted) showMessage(context, t('চ্যাটটি পাওয়া যাচ্ছে না', 'This chat is unavailable'), error: true);
      return;
    }
    if (!context.mounted) return;
    final error = await callEngine.start(id, video);
    if (error != null && context.mounted) showMessage(context, error, error: true);
  }

  /// New call: pick a chat, then voice or video.
  void _newCall(BuildContext context) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (sheet) {
        final chat = sheet.watch<Chat>();
        final t = sheet.watch<Prefs>().t;
        final list = chat.ordered(archived: false).where((c) => c.active).toList();
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (_, controller) => ListView(controller: controller, padding: const EdgeInsets.only(bottom: 16), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(t('নতুন কল', 'New call'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            for (final c in list)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 20, right: 12),
                leading: Avatar(name: chat.titleOf(c), url: chat.avatarOf(c), size: 46, group: c.isGroup && chat.avatarOf(c) == null),
                title: Text(chat.titleOf(c), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w400)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final video in [false, true])
                    IconButton(
                      tooltip: video ? t('ভিডিও কল', 'Video call') : t('ভয়েস কল', 'Voice call'),
                      icon: Icon(video ? LucideIcons.video : LucideIcons.phone, size: 21, color: p.brand),
                      onPressed: () {
                        Navigator.of(sheet).pop();
                        _callChat(context, c.id, video);
                      },
                    ),
                ]),
              ),
          ]),
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    stopUpdates = context.read<Chat>().on('call:ended', (_) => load());
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stopUpdates();
    search.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  /// Takes calls off my own call log only (the other side keeps theirs). No ids means the whole log.
  Future<void> _confirmHide({List<String>? ids}) async {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    final all = ids == null;
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(all ? t('পুরো কল লগ মুছবেন?', 'Clear your call log?') : t('কল লগ থেকে মুছবেন?', 'Delete from call log?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('বাতিল', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('মুছুন', 'Delete'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await api.post('/meet/calls/hide', all ? {'all': true} : {'ids': ids});
      if (!mounted) return;
      setState(() => calls = calls?.where((c) => all ? (c['state'] == 'ringing' || c['state'] == 'active') : !ids.contains(c['id'])).toList());
    } catch (error) {
      if (mounted) showMessage(context, '$error', error: true);
    }
  }

  Future<void> load() async {
    try {
      final r = await retryTemporary(() => api.get('/meet/calls'));
      final list = (r['calls'] as List).cast<Json>();
      if (!mounted) return;
      context.read<Chat>().loadProfiles(list.expand((c) => (c['participants'] as List).map((p) => p['userId'] as String)));
      setState(() {
        calls = list;
        loadFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => loadFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final query = search.text.trim().toLowerCase();
    String nameFor(Json call) {
      final conversation = chat.conversations[call['conversationId']];
      final others = (call['participants'] as List).map((x) => x['userId'] as String).where((u) => u != chat.me).toList();
      return conversation != null ? chat.titleOf(conversation) : (others.isEmpty ? '…' : chat.nameOf(others.first));
    }
    bool isMissed(Json call) => call['initiatorId'] != chat.me && (call['participants'] as List).any((x) => x['userId'] == chat.me && x['state'] == 'missed');
    final filtered = calls?.where((c) => (!missedOnly || isMissed(c)) && (query.isEmpty || nameFor(c).toLowerCase().contains(query))).toList();
    // Back-to-back calls with the same chat, same day and same kind share one row with a count, like WhatsApp.
    final shown = <(Json, List<String>)>[];
    for (final call in filtered ?? const <Json>[]) {
      if (shown.isNotEmpty) {
        final (last, ids) = shown.last;
        final a = DateTime.parse(last['createdAt'] as String).toLocal();
        final b = DateTime.parse(call['createdAt'] as String).toLocal();
        final same = last['conversationId'] != null &&
            last['conversationId'] == call['conversationId'] &&
            isMissed(last) == isMissed(call) &&
            (last['initiatorId'] == chat.me) == (call['initiatorId'] == chat.me) &&
            last['media'] == call['media'] &&
            a.year == b.year && a.month == b.month && a.day == b.day;
        if (same) {
          ids.add(call['id'] as String);
          continue;
        }
      }
      shown.add((call, [call['id'] as String]));
    }
    return Scaffold(
      appBar: searching
          ? AppBar(
              leading: IconButton(
                tooltip: t('বন্ধ করুন', 'Close'),
                icon: const Icon(LucideIcons.arrowLeft),
                onPressed: () => setState(() {
                  searching = false;
                  search.clear();
                }),
              ),
              titleSpacing: 0,
              title: TextField(
                controller: search,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400),
                decoration: InputDecoration(hintText: t('খুঁজুন', 'Search'), filled: false, border: InputBorder.none, focusedBorder: InputBorder.none, enabledBorder: InputBorder.none),
              ),
            )
          : AppBar(
              title: PageTitle(t('কল', 'Calls')),
              titleSpacing: 20,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final missed in [false, true])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(missed ? t('মিসড', 'Missed') : t('সব', 'All')),
                            selected: missedOnly == missed,
                            showCheckmark: false,
                            side: BorderSide.none,
                            shape: const StadiumBorder(),
                            backgroundColor: p.surface2,
                            selectedColor: p.text,
                            labelStyle: TextStyle(color: missedOnly == missed ? p.bg : p.muted),
                            onSelected: (_) => setState(() => missedOnly = missed),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
              BarButton(icon: LucideIcons.search, tooltip: t('খুঁজুন', 'Search'), onPressed: () => setState(() => searching = true)),
              if (calls?.isNotEmpty ?? false) PopupMenuButton<String>(
                tooltip: t('আরও', 'More'),
                position: PopupMenuPosition.under,
                offset: const Offset(0, 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                color: p.surface,
                onSelected: (action) {
                  if (action == 'clear') _confirmHide();
                },
                itemBuilder: (_) => [
                  for (final (value, icon, label) in [
                    if (calls?.isNotEmpty ?? false) ('clear', LucideIcons.trash2, t('কল লগ মুছে ফেলুন', 'Clear call log')),
                  ])
                    PopupMenuItem(
                      value: value,
                      child: Row(children: [
                        Icon(icon, size: 19, color: p.muted),
                        const SizedBox(width: 14),
                        Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
                      ]),
                    ),
                ],
                child: BarButton(icon: LucideIcons.ellipsisVertical, tooltip: t('আরও', 'More')),
              ),
              const SizedBox(width: 12),
            ]),
      floatingActionButton: FloatingActionButton(
        heroTag: 'new-call',
        tooltip: t('নতুন কল', 'New call'),
        onPressed: () => _newCall(context),
        backgroundColor: Palette.fill[1],
        foregroundColor: Palette.onBrand,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: const Icon(LucideIcons.phoneCall),
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: loadFailed && calls == null
            ? Center(child: TextButton(onPressed: load, child: Text(t('কল আবার লোড করুন', 'Retry loading calls'))))
            : calls == null
            ? const Center(child: CircularProgressIndicator())
            : shown.isEmpty
                ? ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.only(top: 8), children: [
                    const SizedBox(height: 70),
                    EmptyState(
                      kind: query.isNotEmpty || missedOnly ? EmptyKind.search : EmptyKind.calls,
                      title: query.isNotEmpty || missedOnly ? t('কিছু পাওয়া যায়নি', 'Nothing found') : t('কোনো কল নেই', 'No calls yet'),
                    ),
                  ])
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(top: 8, bottom: 96),
                    itemCount: shown.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          SectionLabel(t('সাম্প্রতিক', 'Recent')),
                        ]);
                      }
                      final (call, ids) = shown[index - 1];
                      final count = ids.length;
                      final outgoing = call['initiatorId'] == chat.me;
                      final others = (call['participants'] as List).map((x) => x['userId'] as String).where((u) => u != chat.me).toList();
                      final conversation = chat.conversations[call['conversationId']];
                      final name = conversation != null ? chat.titleOf(conversation) : (others.isEmpty ? '…' : chat.nameOf(others.first));
                      final missed = !outgoing && (call['participants'] as List).any((participant) =>
                        participant['userId'] == chat.me && participant['state'] == 'missed');
                      final video = call['media'] == 'video';
                      final time = DateTime.parse(call['createdAt'] as String).toLocal();
                      final length = call['answeredAt'] != null && call['endedAt'] != null
                          ? DateTime.parse(call['endedAt'] as String).difference(DateTime.parse(call['answeredAt'] as String)).inMilliseconds
                          : null;
                      return ListTile(
                        onLongPress: call['state'] == 'ringing' || call['state'] == 'active' ? null : () => _confirmHide(ids: ids),
                        contentPadding: const EdgeInsets.only(left: 16, right: 12),
                        leading: Avatar(name: name, url: conversation != null ? chat.avatarOf(conversation) : null, size: 48, group: conversation?.isGroup ?? false),
                        title: Text(count > 1 ? '$name (${digits('$count', prefs)})' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w400, color: missed ? p.danger : p.text)),
                        subtitle: Row(children: [
                          Icon(outgoing ? LucideIcons.arrowUpRight : LucideIcons.arrowDownLeft, size: 15, color: missed ? p.danger : p.success),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${missed ? t('মিসড', 'Missed') : outgoing ? t('আউটগোয়িং', 'Outgoing') : t('ইনকামিং', 'Incoming')} · ${listTime(time, prefs)}, ${clock(time, prefs)}${length != null ? ' · ${digits(duration(length), prefs)}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.subtle, fontWeight: FontWeight.w400),
                            ),
                          ),
                        ]),
                        trailing: call['conversationId'] == null
                            ? null
                            : IconButton.filledTonal(
                                tooltip: video ? t('ভিডিও কল', 'Video call') : t('ভয়েস কল', 'Voice call'),
                                style: IconButton.styleFrom(backgroundColor: p.surface2, foregroundColor: p.text),
                                icon: Icon(video ? LucideIcons.video : LucideIcons.phone, size: 19),
                                onPressed: () => _callChat(context, call['conversationId'] as String, video),
                              ),
                      );
                    },
                  ),
      ),
    );
  }
}
