import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../core/chat_bubbles.dart';
import '../core/push.dart';
import '../ui/format.dart';
import '../ui/chat_theme.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'bubble.dart';
import 'chat_picker.dart';
import 'bubble_settings.dart';
import '../core/api.dart';
import 'chat_media.dart';
import 'composer.dart';
import 'external_share.dart';
import 'info.dart';
import 'new_chat.dart';
import 'poll_editor.dart';
import 'settings.dart';

class ThreadScreen extends StatefulWidget {
  const ThreadScreen({super.key, required this.conversationId, this.floating = false, this.focusMessageId});
  final String conversationId;
  final bool floating;

  /// A message to scroll to and flash once the chat is open, such as one picked from starred messages.
  final String? focusMessageId;
  @override
  State<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<ThreadScreen> {
  static const _quickReactions = ['👍', '❤️', '😂', '😮', '😢', '🙏'];
  final scroll = ScrollController();
  final _messageViewport = GlobalKey();
  ChatMessage? replyTo;
  ChatMessage? editing;
  final selectedIds = <String>{};
  bool processingSelection = false;
  bool loadFailed = false;
  bool showLatest = false;
  late final Chat chat = context.read<Chat>();

  // Search in this chat (WhatsApp's "Search"): matches newest first, up/down to step through them.
  bool searching = false;
  bool searchingOlder = false;
  final searchText = TextEditingController();
  final searchFocus = FocusNode();
  List<String> hits = const [];
  int hitIndex = 0;
  String? flashId;
  int _lastBuilt = 0;
  int _focusRequest = 0;
  final _rowKeys = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _open();
    scroll.addListener(() {
      final position = scroll.position;
      final away = position.pixels - position.minScrollExtent > 220;
      if (mounted && away != showLatest) setState(() => showLatest = away);
      final thread = chat.threads[widget.conversationId];
      if (thread != null && thread.hasMore && !thread.olderFailed && thread.pageRequest == null &&
          scroll.position.pixels > scroll.position.maxScrollExtent - 200) {
        _older();
      }
    });
  }

  Future<void> _older() => chat.loadOlder(widget.conversationId).catchError((_) {});

  Future<void> _open() async {
    if (loadFailed) setState(() => loadFailed = false);
    try {
      await chat.open(widget.conversationId, floating: widget.floating);
    } catch (_) {
      if (mounted) setState(() => loadFailed = true);
      return;
    }
    final focus = widget.focusMessageId;
    if (focus != null) unawaited(_focus(focus));
  }

  Future<void> _focus(String id) async {
    final request = ++_focusRequest;
    final conversationId = widget.conversationId;
    final target = BigInt.tryParse(id);
    String? previousOldest;
    while (mounted && request == _focusRequest) {
      final thread = chat.threads[conversationId];
      if (thread?.items.any((m) => m.id == id) == true) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || request != _focusRequest) return;
        if (await _reveal(id, request: request)) return;
        break;
      }
      final oldest = thread?.items.where((m) => m.local == null).firstOrNull?.id;
      final oldestNumber = BigInt.tryParse(oldest ?? '');
      if (thread?.hasMore != true || oldest == null || oldest == previousOldest ||
          (target != null && oldestNumber != null && target >= oldestNumber)) {
        break;
      }
      previousOldest = oldest;
      await chat.loadOlder(conversationId).catchError((_) {});
    }
    if (mounted && request == _focusRequest) {
      showMessage(context, context.read<Prefs>().t('মূল বার্তাটি পাওয়া যায়নি।', 'The original message is unavailable.'));
    }
  }

  @override
  void dispose() {
    chat.stopVoice(widget.conversationId);
    if (chat.activeId == widget.conversationId) chat.activeId = null;
    scroll.dispose();
    searchText.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final p = context.palette;
    final colors = ChatThemePreset.resolve(prefs.chatTheme(chat.me, widget.conversationId) ?? prefs.chatTheme(chat.me))
        .colors(Theme.of(context).brightness);
    final t = prefs.t;
    final c = chat.conversations[widget.conversationId];
    final self = c != null && chat.isSelfChat(c);
    final title = c == null ? '' : chat.titleOf(c, fallback: t('চ্যাট', 'Chat'), you: t('আপনি', 'You'));
    final thread = chat.threads[widget.conversationId];
    final items = thread?.items ?? [];
    final selected = items.where((m) => selectedIds.contains(m.id) && _selectable(m)).toList();
    final selecting = selected.isNotEmpty;
    final pins = chat.activePins(widget.conversationId);
    final pinnedIds = pins.map((pin) => pin.id).toSet();
    final canPin = _canManagePins && selecting && selected.every((message) => !message.deleted);
    final unpinSelection = canPin && selected.every((message) => pinnedIds.contains(message.id));
    final bnCount = MaterialLocalizations.of(context).formatDecimal(selected.length);
    final typing = chat.typingIn(widget.conversationId).where((u) => u != chat.me).toList();

    String status = '';
    if (c != null) {
      if (self) {
        status = t('নিজের জন্য মেসেজ এখানে রাখুন', 'Save messages here for yourself');
      } else if (typing.isNotEmpty) {
        status = c.isGroup ? t('${chat.nameOf(typing.first)} লিখছেন…', '${chat.nameOf(typing.first)} is typing…') : t('লিখছেন…', 'typing…');
      } else if (c.isGroup) {
        status = (chat.members[c.id] ?? []).map((m) => chat.nameOf(m.userId, you: t('আপনি', 'You'))).join(', ');
      } else if (chat.online[c.peerId] == true) {
        status = t('অনলাইন', 'online');
      } else {
        status = lastSeen(chat.profiles[c.peerId]?.lastSeenAt, prefs);
      }
    }

    final blocked = c != null && !c.isGroup && (chat.profiles[c.peerId]?.blockedByMe ?? false);
    final canSend = c != null && chat.canSendTo(c);

    final scaffold = Scaffold(
      backgroundColor: colors.wallpaper,
      appBar: selecting ? AppBar(
        backgroundColor: p.surface,
        leading: IconButton(tooltip: t('নির্বাচন বাতিল করুন', 'Clear selection'), icon: const Icon(Icons.close), onPressed: processingSelection ? null : _clearSelection),
        title: Text(t('$bnCount নির্বাচিত', '${selected.length} selected')),
        actions: [
          if (selected.every((m) => (m.text ?? '').isNotEmpty))
            IconButton(tooltip: t('কপি', 'Copy'), icon: const Icon(LucideIcons.copy), onPressed: processingSelection ? null : () => _copy(selected)),
          if (selected.every(Chat.canForward) && (!canPin || selected.length > 1))
            IconButton(tooltip: t('ফরওয়ার্ড', 'Forward'), icon: const ForwardMessageIcon(), onPressed: processingSelection ? null : () => _forward(selected)),
          if (canPin)
            IconButton(
              tooltip: unpinSelection ? t('পিন সরান', 'Unpin') : t('পিন করুন', 'Pin'),
              icon: Icon(unpinSelection ? LucideIcons.pinOff : LucideIcons.pin),
              onPressed: processingSelection ? null : () => _changePins(selected.map((message) => message.id).toList(), pinned: !unpinSelection),
            ),
          IconButton(tooltip: t('মুছুন', 'Delete'), icon: const Icon(LucideIcons.trash2), onPressed: processingSelection ? null : () => _delete(selected)),
          if (selected.length == 1)
            IconButton(tooltip: t('আরও অপশন', 'More options'), icon: const Icon(LucideIcons.ellipsisVertical), onPressed: processingSelection ? null : () => _actions(selected.single)),
        ],
      ) : searching ? AppBar(
        backgroundColor: p.surface,
        leading: IconButton(tooltip: t('বন্ধ করুন', 'Close search'), icon: const Icon(LucideIcons.arrowLeft), onPressed: _endSearch),
        titleSpacing: 0,
        title: TextField(
          controller: searchText,
          focusNode: searchFocus,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _runSearch(),
          onChanged: (_) => setState(() => hits = const []),
          decoration: InputDecoration(hintText: t('এই চ্যাটে খুঁজুন…', 'Search…'), border: InputBorder.none, isDense: true),
        ),
        actions: [
          if (searchingOlder)
            const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)))
          else if (hits.isNotEmpty)
            Center(child: Text(digits('${hitIndex + 1}/${hits.length}', prefs), style: TextStyle(color: p.muted, fontWeight: FontWeight.w700))),
          IconButton(tooltip: t('আগের মিল', 'Older match'), icon: const Icon(LucideIcons.chevronUp), onPressed: hitIndex < hits.length - 1 ? () => _step(1) : null),
          IconButton(tooltip: t('পরের মিল', 'Newer match'), icon: const Icon(LucideIcons.chevronDown), onPressed: hitIndex > 0 ? () => _step(-1) : null),
        ],
      ) : AppBar(
        backgroundColor: p.surface,
        leading: widget.floating ? IconButton(
          tooltip: t('বাবল ছোট করুন', 'Collapse bubble'),
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: SystemNavigator.pop,
        ) : null,
        titleSpacing: 0,
        title: c == null
            ? const SizedBox.shrink()
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openInfo,
                child: Row(children: [
                Avatar(name: title, url: chat.avatarOf(c), size: 40, group: c.isGroup && chat.avatarOf(c) == null),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
                    if (status.isNotEmpty)
                      Text(status, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: typing.isNotEmpty ? p.brand : status == t('অনলাইন', 'online') ? p.success : p.subtle)),
                  ]),
                ),
              ]),
              ),
        actions: [
          if (widget.floating) IconButton(
            tooltip: t('Talkie-তে খুলুন', 'Open in Talkie'),
            icon: const Icon(Icons.open_in_full),
            onPressed: () => _guard(() => bubbleChannel.invokeMethod<void>('openApp', {'device': chat.session.deviceId, 'conversation': widget.conversationId})),
          ),
          if (!widget.floating && c != null && c.active && !self) ...[
            IconButton(icon: const Icon(LucideIcons.video), onPressed: () => callHook?.call(context, c, true)),
            IconButton(icon: const Icon(LucideIcons.phone), onPressed: () => callHook?.call(context, c, false)),
          ],
          if (!widget.floating && c != null) Builder(builder: (button) => IconButton(
            tooltip: t('আরও', 'More options'),
            icon: const Icon(LucideIcons.ellipsisVertical),
            onPressed: () => _chatMenu(c, button),
          )),
        ],
      ),
      body: SafeArea(top: false, child: Column(children: [
        if (pins.isNotEmpty && !selecting && !searching) _pinnedBar(pins),
        if (items.any((m) => m.unreadable == 'not_for_this_device'))
          TextButton.icon(icon: const Icon(Icons.history), label: Text(t('এই ডিভাইসে পুরোনো বার্তা খুলতে ব্যাকআপ দেখুন', 'Check backup to open older messages')),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen(historyFirst: true)));
              if (mounted) await chat.loadOlder(widget.conversationId, initial: true).catchError((_) {});
            }),
        Expanded(
          child: Stack(key: _messageViewport, fit: StackFit.expand, children: [
          if (colors.doodle != null)
            IgnorePointer(child: DecoratedBox(decoration: chatWallpaper(colors))),
          loadFailed && (c == null || (thread?.loaded != true && items.isEmpty))
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(LucideIcons.messageCircle, size: 28),
                    const SizedBox(height: 12),
                    Text(t('চ্যাটের বার্তা লোড করা যায়নি', 'Chat messages couldn’t load')),
                    TextButton(onPressed: _open, child: Text(t('আবার চেষ্টা করুন', 'Try again'))),
                  ]),
                )
              : c == null || (thread?.loaded != true && items.isEmpty)
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
              ? Center(child: Text(t('কথা শুরু করতে একটি বার্তা পাঠান', 'Send a message to start the conversation')))
              : ListView.builder(
                  controller: scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                  itemCount: items.length + (thread!.hasMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == items.length) {
                      return Center(
                        child: thread.pageRequest != null
                            ? const Padding(padding: EdgeInsets.all(16), child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                            : TextButton(
                                onPressed: _older,
                                child: Text(thread.olderFailed
                                    ? t('পুরোনো বার্তা আবার লোড করুন', 'Retry loading older messages')
                                    : t('পুরোনো বার্তা দেখুন', 'Load older messages')),
                              ),
                      );
                    }
                    final i = items.length - 1 - index;
                    final m = items[i];
                    final prev = i > 0 ? items[i - 1] : null;
                    final next = i < items.length - 1 ? items[i + 1] : null;
                    final newDay = prev == null || !sameDay(prev.time, m.time);
                    bool sameRun(ChatMessage? other) => other != null && other.senderId == m.senderId &&
                        other.kind != 'system' && other.kind != 'call' && m.kind != 'call' &&
                        sameDay(other.time, m.time) && other.time.difference(m.time).abs() < const Duration(minutes: 5);
                    final firstOfRun = !sameRun(prev);
                    final lastOfRun = !sameRun(next);
                    final selectable = _selectable(m);
                    final checked = selectable && selectedIds.contains(m.id);
                    final mine = m.senderId == chat.me;
                    final row = m.kind == 'system'
                        ? _DayChip(label: systemText(m, chat, prefs))
                        : Semantics(
                          selected: selecting && selectable ? checked : null,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: selecting && selectable ? () => _toggleSelection(m) : null,
                            onLongPress: selecting && selectable ? () => _toggleSelection(m) : null,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              decoration: BoxDecoration(
                                color: checked ? p.brand.withValues(alpha: 0.12) : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: AbsorbPointer(
                                absorbing: selecting,
                                child: MessageBubble(
                                  key: ValueKey(m.id),
                                  message: m,
                                  conversation: c,
                                  firstOfRun: firstOfRun,
                                  lastOfRun: lastOfRun,
                                  onReply: () => setState(() {
                                    replyTo = m;
                                    editing = null;
                                  }),
                                  onOpenReply: _focus,
                                  onLongPress: () => _selectable(m) ? _toggleSelection(m) : _actions(m),
                                  onForward: processingSelection || !Chat.canForward(m) ? null : () => _forward([m]),
                                ),
                              ),
                            ),
                          ),
                        );
                    _lastBuilt = i;
                    return KeyedSubtree(key: _rowKeys.putIfAbsent(m.id, GlobalKey.new), child: Column(children: [
                      if (newDay) _DayChip(label: dayLabel(m.time, prefs)),
                      if (checked && selected.length == 1 && !m.deleted && m.kind != 'call')
                        _FloatingReactions(
                          key: ValueKey(m.id),
                          viewport: _messageViewport,
                          mine: mine,
                          bar: _reactionBar(m),
                          child: row,
                        )
                      else if (flashId == m.id)
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: 1, end: 0),
                          duration: const Duration(milliseconds: 1400),
                          builder: (_, v, child) => DecoratedBox(
                            decoration: BoxDecoration(color: p.brand.withValues(alpha: 0.22 * v)),
                            child: child,
                          ),
                          child: row,
                        )
                      else
                        row,
                    ]));
                  },
                ),
            if (showLatest && !selecting && items.isNotEmpty)
              Positioned(
                right: 14,
                bottom: 12,
                child: Material(
                  elevation: 4,
                  color: p.surface,
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: t('সর্বশেষ বার্তায় যান', 'Jump to latest message'),
                    icon: Icon(LucideIcons.chevronDown, color: p.brand),
                    onPressed: () {
                      if (!scroll.hasClients) return;
                      scroll.animateTo(scroll.position.minScrollExtent, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
                    },
                  ),
                ),
              ),
          ]),
        ),
        if (c != null && canSend)
          ExcludeSemantics(excluding: selecting, child: AbsorbPointer(absorbing: selecting, child: Composer(
            conversationId: widget.conversationId,
            selecting: selecting,
            replyTo: replyTo,
            editing: editing,
            onCancel: () => setState(() {
              replyTo = null;
              editing = null;
            }),
          )))
        else if (c != null)
          SafeArea(
            top: false,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              color: p.surface,
              child: Text(
                blocked ? t('আপনি এই ব্যক্তিকে ব্লক করেছেন', 'You blocked this person') : (!c.active ? t('আপনি আর এই গ্রুপে নেই', 'You are no longer in this group') : t('শুধু অ্যাডমিনরা পাঠাতে পারেন', 'Only admins can send')),
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ])),
    );
    return PopScope(
      canPop: !selecting && !processingSelection,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting && !processingSelection) _clearSelection();
      },
      child: ChatThemeScope(colors: colors, child: scaffold),
    );
  }

  bool _selectable(ChatMessage m) => m.kind != 'system' && m.local == null;

  void _clearSelection() => setState(selectedIds.clear);

  bool get _canManagePins {
    final conversation = chat.conversations[widget.conversationId];
    return conversation != null && conversation.active &&
        (conversation.group?['editInfoPolicy'] != 'admins' || conversation.isAdmin);
  }

  Future<void> _changePins(List<String> ids, {required bool pinned}) async {
    if (processingSelection) return;
    final t = context.read<Prefs>().t;
    final active = chat.activePins(widget.conversationId).map((pin) => pin.id).toSet();
    final targets = ids.where((id) => active.contains(id) != pinned).toList();
    if (targets.isEmpty) return;
    int? seconds;
    if (pinned) {
      if (active.length + targets.length > ChatPin.limit) {
        showMessage(context, t('সর্বোচ্চ ১০টি বার্তা পিন করা যাবে। আগে একটি পিন সরান।', 'You can pin up to 10 messages. Unpin a message to make room.'), error: true);
        return;
      }
      var duration = 604800;
      final choice = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        builder: (sheet) => StatefulBuilder(builder: (sheet, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text(targets.length == 1 ? t('বার্তা পিন করুন', 'Pin message') : t('বার্তাগুলো পিন করুন', 'Pin messages'),
                style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 8),
              RadioGroup<int>(
                groupValue: duration,
                onChanged: (value) { if (value != null) update(() => duration = value); },
                child: Column(children: [
                  RadioListTile(value: 86400, title: Text(t('২৪ ঘণ্টার জন্য', 'For 24 hours'))),
                  RadioListTile(value: 604800, title: Text(t('৭ দিনের জন্য', 'For 7 days'))),
                  RadioListTile(value: 0, title: Text(t('পিন না সরানো পর্যন্ত', 'Until unpinned'))),
                ]),
              ),
              const SizedBox(height: 8),
              FilledButton(onPressed: () => Navigator.pop(sheet, duration), child: Text(t('পিন করুন', 'Pin'))),
            ]),
          ),
        )),
      );
      if (!mounted || choice == null) return;
      seconds = choice == 0 ? null : choice;
    }
    setState(() => processingSelection = true);
    try {
      await chat.changePins(widget.conversationId, targets, pinned: pinned, seconds: seconds);
      if (mounted) {
        _clearSelection();
        showMessage(context, pinned ? t('বার্তা পিন হয়েছে', 'Messages pinned') : t('পিন সরানো হয়েছে', 'Messages unpinned'));
      }
    } catch (error) {
      if (mounted) {
        final limit = error is ApiError && error.details?['reason'] == 'pin_limit';
        showMessage(context, limit
            ? t('সর্বোচ্চ ১০টি বার্তা পিন করা যাবে। আগে একটি পিন সরান।', 'You can pin up to 10 messages. Unpin a message to make room.')
            : t('পিন আপডেট হয়নি। আবার চেষ্টা করুন।', 'Couldn’t update pins. Try again.'), error: true);
      }
    } finally {
      if (mounted) setState(() => processingSelection = false);
    }
  }

  String _pinPreview(ChatPin pin, Prefs prefs) {
    final latest = chat.threads[widget.conversationId]?.items.where((message) => message.id == pin.id).firstOrNull;
    final text = preview(latest ?? pin.message, chat, prefs);
    return text.isEmpty ? prefs.t('পিন করা বার্তা', 'Pinned message') : text;
  }

  Widget _pinnedBar(List<ChatPin> pins) {
    final prefs = context.read<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final label = t('পিন করা বার্তা', 'Pinned messages');
    return Material(
      color: p.surface,
      shape: Border(bottom: BorderSide(color: p.border)),
      child: Row(children: [
        Expanded(child: ListTile(
          dense: true,
          leading: Icon(LucideIcons.pin, color: p.brand, size: 20),
          title: Text(pins.length == 1 ? t('পিন করা বার্তা', 'Pinned message') : '$label · ${digits(pins.length.toString(), prefs)}',
            style: TextStyle(color: p.brand, fontSize: 12, fontWeight: FontWeight.w600)),
          subtitle: Text(_pinPreview(pins.first, prefs), maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.text, fontSize: 14)),
          onTap: () => _focus(pins.first.id),
        )),
        IconButton(
          tooltip: t('সব পিন দেখুন', 'View pinned messages'),
          icon: Icon(LucideIcons.list, color: p.text, size: 20),
          onPressed: _showPins,
        ),
        const SizedBox(width: 4),
      ]),
    );
  }

  Future<void> _showPins() async {
    final prefs = context.read<Prefs>();
    final t = prefs.t;
    final choice = await showModalBottomSheet<({String id, bool unpin})>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * .72),
          child: ListenableBuilder(
            listenable: chat,
            builder: (_, _) {
              final pins = chat.activePins(widget.conversationId);
              return ListView(shrinkWrap: true, children: [
                ListTile(title: Text(t('পিন করা বার্তা', 'Pinned messages'), style: Theme.of(sheet).textTheme.titleLarge)),
                if (pins.isEmpty) ListTile(title: Text(t('পিন করা বার্তা নেই', 'No pinned messages'))),
                for (final pin in pins)
                  ListTile(
                    leading: const Icon(LucideIcons.pin, size: 18),
                    title: Text(_pinPreview(pin, prefs), maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(pin.expiresAt == null ? t('পিন না সরানো পর্যন্ত', 'Until unpinned')
                        : t('মেয়াদ: ${listTime(pin.expiresAt!.toLocal(), prefs)}', 'Expires ${listTime(pin.expiresAt!.toLocal(), prefs)}')),
                    onTap: () => Navigator.pop(sheet, (id: pin.id, unpin: false)),
                    trailing: _canManagePins ? IconButton(
                      tooltip: t('পিন সরান', 'Unpin'),
                      icon: const Icon(LucideIcons.pinOff, size: 18),
                      onPressed: () => Navigator.pop(sheet, (id: pin.id, unpin: true)),
                    ) : null,
                  ),
              ]);
            },
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.unpin) {
      await _changePins([choice.id], pinned: false);
    } else {
      await _focus(choice.id);
    }
  }

  Widget _reactionBar(ChatMessage message) {
    final p = context.palette;
    final t = context.read<Prefs>().t;
    final current = message.reactions.where((r) => r.userIds.contains(chat.me)).firstOrNull?.emoji;
    return Material(
      color: p.surface,
      elevation: 4,
      borderRadius: BorderRadius.circular(28),
      child: Wrap(
        children: [
          for (final emoji in _quickReactions)
            IconButton(
              tooltip: t('প্রতিক্রিয়া $emoji', 'React $emoji'),
              isSelected: emoji == current,
              style: IconButton.styleFrom(minimumSize: const Size(40, 44), padding: EdgeInsets.zero,
                backgroundColor: emoji == current ? p.brandSoft : null),
              icon: Text(emoji, style: const TextStyle(fontSize: 22)),
              onPressed: processingSelection ? null : () {
                _clearSelection();
                _guard(() => chat.react(widget.conversationId, message.id, current == emoji ? null : emoji));
              },
            ),
        ],
      ),
    );
  }

  void _toggleSelection(ChatMessage m) {
    if (processingSelection) return;
    FocusScope.of(context).unfocus();
    if (selectedIds.isEmpty) HapticFeedback.selectionClick();
    setState(() {
      if (!selectedIds.remove(m.id)) selectedIds.add(m.id);
    });
  }

  Future<void> _runOnMessages(List<ChatMessage> messages, Future<void> Function(ChatMessage) run, {VoidCallback? onSuccess}) async {
    if (processingSelection) return;
    setState(() => processingSelection = true);
    try {
      await _guard(() async {
        for (final message in messages) {
          await run(message);
          if (mounted) setState(() => selectedIds.remove(message.id));
        }
        if (mounted) onSuccess?.call();
      });
    } finally {
      if (mounted) setState(() => processingSelection = false);
    }
  }

  Future<void> _copy(List<ChatMessage> messages) => _guard(() async {
    await Clipboard.setData(ClipboardData(text: messages.map((m) => m.text!).join('\n')));
    if (!mounted) return;
    final t = context.read<Prefs>().t;
    _clearSelection();
    showMessage(context, t('কপি হয়েছে', 'Copied'));
  });

  static bool _matches(ChatMessage m, String needle) {
    if (m.deleted || m.kind == 'system' || m.kind == 'call') return false;
    if ((m.text ?? '').toLowerCase().contains(needle)) return true;
    return m.attachments.any((a) => (a['name'] as String? ?? '').toLowerCase().contains(needle));
  }

  void _startSearch() {
    setState(() {
      searching = true;
      hits = const [];
      hitIndex = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => searchFocus.requestFocus());
  }

  void _endSearch() {
    searchText.clear();
    searchFocus.unfocus();
    setState(() {
      searching = false;
      hits = const [];
      flashId = null;
    });
  }

  /// Newest match first. Older pages load on their own until something matches.
  Future<void> _runSearch() async {
    final needle = searchText.text.trim().toLowerCase();
    List<String> find() => [
      for (final m in (chat.threads[widget.conversationId]?.items ?? const <ChatMessage>[]).reversed)
        if (needle.isNotEmpty && _matches(m, needle)) m.id,
    ];
    var found = find();
    setState(() {
      hits = found;
      hitIndex = 0;
    });
    if (needle.isEmpty) return;
    if (found.isEmpty) {
      setState(() => searchingOlder = true);
      for (var page = 0; page < 12; page++) {
        final thread = chat.threads[widget.conversationId];
        if (thread == null || !thread.hasMore || thread.olderFailed || !mounted || searchText.text.trim().toLowerCase() != needle) break;
        await chat.loadOlder(widget.conversationId).catchError((_) {});
        found = find();
        if (found.isNotEmpty) break;
      }
      if (!mounted) return;
      setState(() {
        searchingOlder = false;
        hits = found;
        hitIndex = 0;
      });
      if (found.isEmpty) {
        showMessage(context, context.read<Prefs>().t('কিছু পাওয়া যায়নি', 'No results'));
        return;
      }
    }
    await _reveal(found.first);
  }

  Future<void> _step(int by) async {
    if (hits.isEmpty) return;
    setState(() => hitIndex = (hitIndex + by).clamp(0, hits.length - 1));
    await _reveal(hits[hitIndex]);
  }

  /// Scrolls until the message is built, then centres it and makes it glow for a moment.
  Future<bool> _reveal(String id, {int? request}) async {
    final visited = <double>{};
    var found = false;
    while (mounted && (request == null || request == _focusRequest) && scroll.hasClients) {
      final items = chat.threads[widget.conversationId]?.items ?? const <ChatMessage>[];
      final target = items.indexWhere((m) => m.id == id);
      if (target < 0) break;
      final row = _rowKeys[id]?.currentContext;
      if (row != null && row.mounted) {
        await Scrollable.ensureVisible(row, alignment: 0.45, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
        found = true;
        break;
      }
      final step = scroll.position.viewportDimension * 0.85;
      final older = target < _lastBuilt;
      final next = (scroll.position.pixels + (older ? step : -step)).clamp(scroll.position.minScrollExtent, scroll.position.maxScrollExtent);
      if (next == scroll.position.pixels || !visited.add(next)) break;
      scroll.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!found || !mounted || (request != null && request != _focusRequest)) return false;
    setState(() => flashId = id);
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (mounted && flashId == id) setState(() => flashId = null);
    });
    return true;
  }

  void _openInfo() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationInfoScreen(conversationId: widget.conversationId)));

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (mounted) showMessage(context, error is ApiError ? error.message : context.read<Prefs>().t('কিছু একটা সমস্যা হয়েছে।', 'Something went wrong.'), error: true);
    }
  }

  /// WhatsApp's chat menu: drops from the ⋮ button, items differ for a person, a group and your own chat.
  Future<void> _chatMenu(Conversation c, BuildContext button) async {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    final muted = c.mutedUntil != null && DateTime.parse(c.mutedUntil!).isAfter(DateTime.now());
    final navigator = Navigator.of(context);
    final self = chat.isSelfChat(c);
    final members = chat.members[c.id] ?? const [];
    final canAdd = c.isGroup && c.active && (c.isAdmin || c.group?['addMemberPolicy'] == 'all');

    final box = button.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final corner = box.localToGlobal(Offset(box.size.width, box.size.height - 6), ancestor: overlay);
    final position = RelativeRect.fromLTRB(corner.dx - 1, corner.dy, overlay.size.width - corner.dx + 6, 0);

    PopupMenuEntry<String> entry(String value, String label, {bool danger = false}) => PopupMenuItem<String>(
          value: value,
          height: 50,
          child: Text(label, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: danger ? p.danger : p.text)),
        );
    const line = PopupMenuDivider(height: 9);

    final choice = await showMenu<String>(
      context: context,
      position: position,
      color: p.surface,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 280),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: p.border.withValues(alpha: 0.6))),
      popUpAnimationStyle: AnimationStyle(duration: const Duration(milliseconds: 200), reverseDuration: const Duration(milliseconds: 140)),
      items: [
        if (canAdd) ...[entry('add', t('সদস্য যোগ করুন', 'Add members')), line],
        if (!c.isGroup && !self) entry('group', t('নতুন গ্রুপ', 'New group')),
        if (!self) entry('info', c.isGroup ? t('গ্রুপের তথ্য', 'Group info') : t('কন্টাক্ট দেখুন', 'View contact')),
        entry('search', t('খুঁজুন', 'Search')),
        entry('media', c.isGroup ? t('গ্রুপের মিডিয়া', 'Group media') : t('মিডিয়া, লিংক ও ডকস', 'Media, links and docs')),
        if (!self) entry('mute', muted ? t('নোটিফিকেশন চালু করুন', 'Unmute notifications') : t('নোটিফিকেশন মিউট', 'Mute notifications')),
        if (c.active && (!c.isGroup || c.isAdmin)) entry('disappearing', t('হারিয়ে যাওয়া মেসেজ', 'Disappearing messages')),
        entry('theme', t('চ্যাট থিম', 'Chat theme')),
        if (bubblePlatform && c.active) entry('bubble', t('বাবলে খুলুন', 'Open as bubble')),
        line,
        entry('pin', c.pinned ? t('চ্যাট আনপিন', 'Unpin chat') : t('চ্যাট পিন', 'Pin chat')),
        entry('archive', c.archived ? t('আর্কাইভ থেকে সরান', 'Unarchive chat') : t('চ্যাট আর্কাইভ', 'Archive chat')),
        if (!self) entry('unread', t('অপঠিত চিহ্নিত করুন', 'Mark as unread')),
        line,
        entry('clear', t('চ্যাট খালি করুন', 'Clear chat'), danger: true),
        if (!c.isGroup || !c.active) entry('delete', t('চ্যাট মুছুন', 'Delete chat'), danger: true),
      ],
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'group':
        await navigator.push(MaterialPageRoute(builder: (_) => const NewChatScreen(group: true)));
      case 'add':
        await navigator.push(MaterialPageRoute(builder: (_) => NewChatScreen(addTo: c.id, existing: members.map((m) => m.userId).toList())));
      case 'info':
      case 'disappearing':
        _openInfo();
      case 'search':
        _startSearch();
      case 'media':
        await navigator.push(MaterialPageRoute(builder: (_) => ChatMediaScreen(conversationId: c.id)));
      case 'mute':
        await _guard(() => chat.updateSettings(c.id, {'mutedUntil': muted ? null : DateTime.now().add(const Duration(hours: 8)).toUtc().toIso8601String()}));
      case 'theme':
        await _guard(() => showChatThemePicker(context, chat.me, conversation: c.id));
      case 'bubble':
        await _openBubble(c);
      case 'pin':
        await _guard(() => chat.updateSettings(c.id, {'pinned': !c.pinned}));
      case 'archive':
        await _guard(() async {
          final archiving = !c.archived;
          await chat.updateSettings(c.id, {'archived': archiving});
          if (archiving) navigator.pop();
        });
      case 'unread':
        await _guard(() async {
          await chat.updateSettings(c.id, {'markedUnread': true});
          navigator.pop();
        });
      case 'clear':
        if (await _confirm(t('চ্যাট খালি করবেন?', 'Clear this chat?'), t('খালি করুন', 'Clear'))) await _guard(() => chat.clearChat(c.id));
      case 'delete':
        if (!await _confirm(t('চ্যাটটি মুছবেন?', 'Delete this chat?'), t('মুছুন', 'Delete'))) return;
        await _guard(() async {
          await chat.deleteConversation(c.id);
          navigator.pop();
        });
    }
  }

  Future<void> _openBubble(Conversation c) => _guard(() async {
    final t = context.read<Prefs>().t;
    final navigator = Navigator.of(context);
    final device = chat.session.deviceId;
    final status = await bubbleStatus(device);
    if (!mounted) return;
    if (!status.supported || device == null) {
      showMessage(context, t('চ্যাট বাবলের জন্য Android 11 বা পরের ভার্সন লাগবে।', 'Chat bubbles need Android 11 or later.'));
      return;
    }
    // Bubbles off in Talkie: go to Settings, where the bubble switch is marked; open the bubble on return if it was turned on.
    if (!status.enabled) {
      await navigator.push(MaterialPageRoute(builder: (_) => const SettingsScreen(highlightBubbles: true)));
      final after = await bubbleStatus(device);
      if (!mounted || !after.enabled || !after.allowed || !after.notifications) return;
    } else if (!status.allowed || !status.notifications) {
      if (!await enableBubbles(context, device) || !mounted) return;
    }
    final shown = await push.openBubble(conversation: c.id, device: device, user: chat.me,
      title: chat.titleOf(c, fallback: t('চ্যাট', 'Chat')), locale: context.read<Prefs>().locale, avatarUrl: chat.avatarOf(c));
    if (mounted && !shown) {
      showMessage(context, t('নোটিফিকেশন থেকে বাবল খুলে দেখুন।', 'Try opening the bubble from the notification.'));
    }
  });

  Future<bool> _confirm(String title, String action) async {
    final t = context.read<Prefs>().t;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: Text(action, style: TextStyle(color: context.palette.danger))),
        ],
      ),
    );
    return yes == true;
  }

  Future<void> _info(ChatMessage m) async {
    final t = context.read<Prefs>().t;
    ({List<String> readBy, List<String> deliveredTo})? info;
    await _guard(() async => info = await chat.messageInfo(m.id));
    if (!mounted || info == null) return;
    final p = context.palette;
    Widget people(String label, List<String> ids, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: color)),
          const SizedBox(height: 6),
          if (ids.isEmpty) Text('-', style: TextStyle(color: p.subtle)),
          for (final id in ids)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Avatar(name: chat.nameOf(id), url: chat.profiles[id]?.avatarUrl, size: 34),
                const SizedBox(width: 10),
                Expanded(child: Text(chat.nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
              ]),
            ),
        ]);
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t('মেসেজের তথ্য', 'Message info'), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            people(t('পড়েছেন', 'Read by'), info!.readBy, Colors.lightBlue),
            const SizedBox(height: 16),
            people(t('পৌঁছেছে', 'Delivered to'), info!.deliveredTo, p.muted),
          ]),
        ),
      ),
    );
  }

  Future<void> _forward(List<ChatMessage> messages) async {
    final t = context.read<Prefs>().t;
    final targets = await pickChats(context, title: t('ফরওয়ার্ড করুন', 'Forward to'));
    if (targets == null || targets.isEmpty || !mounted) return;
    await _runOnMessages(messages, (message) async {
      for (final target in targets) {
        await chat.forward(target.id, message);
      }
    }, onSuccess: () => showMessage(context, targets.length == 1
        ? t('${chat.titleOf(targets.single, you: t('আপনি', 'You'))}-কে পাঠানো হয়েছে', 'Sent to ${chat.titleOf(targets.single, you: 'You')}')
        : t('${targets.length}টি চ্যাটে পাঠানো হয়েছে', 'Sent to ${targets.length} chats')));
  }

  Future<void> _actions(ChatMessage m) async {
    final t = context.read<Prefs>().t;
    final mine = m.senderId == chat.me;
    HapticFeedback.mediumImpact();
    if (m.deleted) {
      await _delete([m]);
      return;
    }
    if (m.local != null) {
      if (m.local == 'failed') {
        showModalBottomSheet<void>(
          context: context,
          builder: (sheet) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (chat.canRetrySend(m)) ListTile(
              leading: const Icon(LucideIcons.rotateCw),
              title: Text(t('আবার পাঠান', 'Retry'), style: const TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(sheet);
                _guard(() => chat.retrySend(m));
              },
            ),
            ListTile(
              leading: const Icon(LucideIcons.trash2),
              title: Text(t('সরিয়ে দিন', 'Remove failed message')),
              onTap: () { Navigator.pop(sheet); chat.discardFailed(m); },
            ),
            ]),
          ),
        );
      }
      return;
    }
    final editable = mine && m.kind == 'text' && DateTime.now().difference(m.time).inMinutes < 15;
    final editablePoll = mine && m.poll != null && !(m.pollVotes?.any((vote) => vote.value.isNotEmpty) ?? false);
    final pinned = chat.activePins(widget.conversationId).any((pin) => pin.id == m.id);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          _item(sheet, LucideIcons.reply, t('উত্তর দিন', 'Reply'), () => setState(() {
                selectedIds.clear();
                replyTo = m;
                editing = null;
              })),
          if ((m.text ?? '').isNotEmpty)
            _item(sheet, LucideIcons.copy, t('কপি', 'Copy'), () => _copy([m])),
          if (Chat.canForward(m))
            _item(sheet, LucideIcons.replyAll, t('ফরওয়ার্ড', 'Forward'), () => _forward([m]), forward: true),
          if (!m.deleted && m.unreadable == null && ((m.text ?? '').trim().isNotEmpty || m.attachments.isNotEmpty))
            _item(sheet, LucideIcons.share2, t('অন্য অ্যাপে শেয়ার', 'Share to another app'), () => shareOutsideTalkie(context, m)),
          if (editable) _item(sheet, LucideIcons.pencil, t('সম্পাদনা', 'Edit'), () => setState(() {
                selectedIds.clear();
                editing = m;
                replyTo = null;
              })),
          if (editablePoll) _item(sheet, LucideIcons.pencil, t('পোল সম্পাদনা করুন', 'Edit poll'),
            () {
              setState(selectedIds.clear);
              unawaited(showPollEditor(context, widget.conversationId, message: m));
            }),
          if (mine) _item(sheet, LucideIcons.info, t('তথ্য', 'Info'), () => _info(m)),
          if (!mine && chat.conversations[widget.conversationId]?.isGroup == true && m.kind != 'system')
            _item(sheet, LucideIcons.messageCircle, t('${chat.nameOf(m.senderId)}-কে মেসেজ', 'Message ${chat.nameOf(m.senderId)}'), () => _messagePrivately(m.senderId)),
          _item(sheet, m.starred ? LucideIcons.starOff : LucideIcons.star, m.starred ? t('তারকা সরান', 'Unstar') : t('তারকা দিন', 'Star'), () => chat.star(widget.conversationId, m.id, !m.starred)),
          if (_canManagePins && !m.deleted && m.kind != 'system')
            _item(sheet, pinned ? LucideIcons.pinOff : LucideIcons.pin, pinned ? t('পিন সরান', 'Unpin') : t('পিন করুন', 'Pin'), () => _changePins([m.id], pinned: !pinned)),
          _item(sheet, LucideIcons.trash2, t('মুছুন', 'Delete'), () => _delete([m]), danger: true),
        ])),
      ),
    );
  }

  Future<void> _messagePrivately(String userId) async {
    try {
      final id = await chat.startDirect(userId);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(conversationId: id)));
    } catch (_) {
      if (mounted) showMessage(context, context.read<Prefs>().t('চ্যাট খোলা যায়নি', 'Couldn’t open the chat'), error: true);
    }
  }

  Widget _item(BuildContext sheet, IconData icon, String label, VoidCallback onTap, {bool danger = false, bool forward = false}) {
    final color = danger ? context.palette.danger : context.palette.text;
    return ListTile(
      leading: forward ? ForwardMessageIcon(color: color) : Icon(icon, color: color),
      title: Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
      onTap: () {
        Navigator.pop(sheet);
        onTap();
      },
    );
  }

  Future<void> _delete(List<ChatMessage> messages) async {
    final t = context.read<Prefs>().t;
    final c = chat.conversations[widget.conversationId];
    final now = DateTime.now();
    final forEveryone = messages.every((m) => !m.deleted && (m.senderId == chat.me
        ? now.difference(m.time).inHours < 48
        : c?.isGroup == true && c!.isAdmin && c.active));
    final scope = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t('বার্তা মুছবেন?', messages.length == 1 ? 'Delete message?' : 'Delete ${messages.length} messages?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
          TextButton(onPressed: () => Navigator.pop(dialog, 'me'), child: Text(t('আমার জন্য', 'For me'))),
          if (forEveryone) TextButton(onPressed: () => Navigator.pop(dialog, 'everyone'), child: Text(t('সবার জন্য', 'For everyone'), style: TextStyle(color: context.palette.danger))),
        ],
      ),
    );
    if (scope == null || !mounted) return;
    await _runOnMessages(messages, (message) => chat.deleteMessage(widget.conversationId, message.id, scope));
  }
}

/// Lets the calls feature plug the call buttons in without the chat screens depending on it.
void Function(BuildContext context, Conversation conversation, bool video)? callHook;

class _DayChip extends StatelessWidget {
  const _DayChip({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: p.surface.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(99)),
          child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.muted)),
        ),
      ),
    );
  }
}


class _FloatingReactions extends StatefulWidget {
  const _FloatingReactions({super.key, required this.viewport, required this.mine, required this.bar, required this.child});
  final GlobalKey viewport;
  final bool mine;
  final Widget bar;
  final Widget child;

  @override
  State<_FloatingReactions> createState() => _FloatingReactionsState();
}

class _FloatingReactionsState extends State<_FloatingReactions> {
  final _overlay = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _overlay,
    child: widget.child,
    overlayChildBuilder: (context, info) {
      final viewport = widget.viewport.currentContext?.findRenderObject();
      if (viewport is! RenderBox || !viewport.hasSize) return const SizedBox.shrink();
      final overlayBox = Overlay.of(context).context.findRenderObject();
      final frame = viewport.localToGlobal(Offset.zero, ancestor: overlayBox) & viewport.size;
      final row = MatrixUtils.transformRect(info.childPaintTransform, Offset.zero & info.childSize);
      const barHeight = 48.0;
      const gap = 4.0;
      if (!frame.overlaps(row) || frame.height < barHeight + gap * 2) return const SizedBox.shrink();
      final above = row.top - barHeight - gap;
      final top = (above >= frame.top ? above : row.bottom + gap)
          .clamp(frame.top + gap, frame.bottom - barHeight - gap);
      return Positioned(
        top: top,
        left: widget.mine ? null : frame.left + 8,
        right: widget.mine ? info.overlaySize.width - frame.right + 8 : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (frame.width - 16).clamp(0, 288)),
          child: widget.bar,
        ),
      );
    },
  );
}
