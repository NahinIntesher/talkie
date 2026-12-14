import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/prefs.dart';
import '../core/realtime.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../status/status.dart';
import '../status/status_screen.dart';
import 'camera_share.dart';
import 'info.dart';
import 'new_chat.dart';
import 'settings.dart';
import 'starred.dart';
import 'thread.dart';
import 'empty_state.dart';

void openThread(BuildContext context, String conversationId, {String? focusMessageId}) {
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => ThreadScreen(conversationId: conversationId, focusMessageId: focusMessageId),
  ));
}

class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, this.archived = false, this.homeTabActive});
  final bool archived;
  /// Home owns the back action when this screen is in its IndexedStack.
  final bool? homeTabActive;
  @override
  State<ChatsScreen> createState() => ChatsScreenState();
}

class ChatsScreenState extends State<ChatsScreen> with WidgetsBindingObserver {
  final search = TextEditingController();
  final _searchFocus = FocusNode();
  bool _keyboardWasVisible = false;
  String filter = 'all';

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_searchFocusChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  void _searchFocusChanged() => setState(() {});

  @override
  void didChangeMetrics() {
    final keyboardVisible = View.of(context).viewInsets.bottom > 0;
    // Android can dismiss the IME before the route receives a back event.
    if (_keyboardWasVisible && !keyboardVisible) _searchFocus.unfocus();
    _keyboardWasVisible = keyboardVisible;
  }

  /// WhatsApp-style selection: long-press a chat, then tap more; the app bar turns into the actions.
  final selected = <String>{};
  bool get selecting => selected.isNotEmpty;

  void toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() => selected.contains(id) ? selected.remove(id) : selected.add(id));
  }

  void clearSelection() => setState(selected.clear);

  bool dismissLocalBackState() {
    if (selecting) {
      clearSelection();
      return true;
    }
    if (_searchFocus.hasFocus) {
      _searchFocus.unfocus();
      return true;
    }
    return false;
  }

  List<Conversation> _picked(Chat chat) => [for (final id in selected) ?chat.conversations[id]];

  Future<void> _run(Future<void> Function() action) async {
    final t = context.read<Prefs>().t;
    try {
      await action();
    } catch (_) {
      if (mounted) showMessage(context, t('কিছু একটা সমস্যা হয়েছে।', 'Something went wrong.'), error: true);
    }
  }

  Future<void> _pin(Chat chat, List<Conversation> picked) async {
    final t = context.read<Prefs>().t;
    final pin = picked.any((c) => !c.pinned);
    if (pin) {
      final already = chat.conversations.values.where((c) => c.pinned && !c.archived).length;
      final adding = picked.where((c) => !c.pinned).length;
      if (already + adding > 3) {
        showMessage(context, t('সর্বোচ্চ ৩টি চ্যাট পিন করা যায়', 'You can only pin up to 3 chats'));
        return;
      }
    }
    clearSelection();
    await _run(() => Future.wait([for (final c in picked) if (c.pinned != pin) chat.updateSettings(c.id, {'pinned': pin})]));
  }

  Future<void> _mute(Chat chat, List<Conversation> picked) async {
    final t = context.read<Prefs>().t;
    final now = DateTime.now();
    final allMuted = picked.every((c) => c.mutedUntil != null && DateTime.parse(c.mutedUntil!).isAfter(now));
    if (allMuted) {
      clearSelection();
      await _run(() => Future.wait([for (final c in picked) chat.updateSettings(c.id, {'mutedUntil': null})]));
      return;
    }
    final choice = await showModalBottomSheet<Duration>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(t('নোটিফিকেশন মিউট করুন', 'Mute notifications'), style: Theme.of(sheet).textTheme.titleLarge),
          ),
          for (final (label, duration) in [
            (t('৮ ঘণ্টা', '8 hours'), const Duration(hours: 8)),
            (t('১ সপ্তাহ', '1 week'), const Duration(days: 7)),
            (t('সবসময়', 'Always'), const Duration(days: 3650)),
          ])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(LucideIcons.bellOff),
              title: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              onTap: () => Navigator.pop(sheet, duration),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final until = DateTime.now().add(choice).toUtc().toIso8601String();
    clearSelection();
    await _run(() => Future.wait([for (final c in picked) chat.updateSettings(c.id, {'mutedUntil': until})]));
  }

  Future<void> _archive(Chat chat, List<Conversation> picked) async {
    final t = context.read<Prefs>().t;
    final archive = !widget.archived;
    final ids = [for (final c in picked) c.id];
    clearSelection();
    await _run(() => Future.wait([for (final id in ids) chat.updateSettings(id, {'archived': archive})]));
    if (!mounted) return;
    final n = digits('${ids.length}', context.read<Prefs>());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(archive ? t('$nটি চ্যাট আর্কাইভ হয়েছে', '$n chat${ids.length == 1 ? '' : 's'} archived') : t('$nটি চ্যাট আর্কাইভ থেকে সরানো হয়েছে', '$n chat${ids.length == 1 ? '' : 's'} unarchived')),
        action: SnackBarAction(
          label: t('ফিরিয়ে আনুন', 'Undo'),
          onPressed: () => _run(() => Future.wait([for (final id in ids) chat.updateSettings(id, {'archived': !archive})])),
        ),
      ));
  }

  Future<bool> _confirm(String title, String action, {Widget? content}) async {
    final t = context.read<Prefs>().t;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: content,
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.palette.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return yes == true;
  }

  Future<void> _more(Chat chat, List<Conversation> picked, String action) async {
    final t = context.read<Prefs>().t;
    final one = picked.length == 1 ? picked.first : null;
    switch (action) {
      case 'read':
        clearSelection();
        await _run(() => Future.wait([for (final c in picked) chat.markConversationRead(c.id)]));
      case 'unread':
        clearSelection();
        await _run(() => Future.wait([for (final c in picked) chat.updateSettings(c.id, {'markedUnread': true})]));
      case 'all':
        final everything = chat.ordered(archived: widget.archived).map((c) => c.id);
        setState(() => selected.addAll(everything));
      case 'info':
        clearSelection();
        if (one != null) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationInfoScreen(conversationId: one.id)));
      case 'block':
        if (one?.peerId == null) return;
        final blocked = chat.profiles[one!.peerId]?.blockedByMe == true;
        final name = chat.titleOf(one);
        if (!blocked && !await _confirm(t('$name-কে ব্লক করবেন?', 'Block $name?'), t('ব্লক', 'Block'))) return;
        clearSelection();
        await _run(() => chat.setBlocked(one.peerId!, !blocked));
      case 'clear':
        if (!await _confirm(
          picked.length == 1 ? t('চ্যাটের মেসেজ মুছবেন?', 'Clear this chat?') : t('এই চ্যাটগুলোর মেসেজ মুছবেন?', 'Clear these chats?'),
          t('মুছুন', 'Clear'),
        )) {
          return;
        }
        clearSelection();
        await _run(() => Future.wait([for (final c in picked) chat.clearChat(c.id)]));
      case 'exit':
        if (one == null || !await _confirm(t('গ্রুপ থেকে বের হবেন?', 'Exit this group?'), t('বের হন', 'Exit'))) return;
        clearSelection();
        await _run(() => chat.removeMember(one.id, chat.me));
      case 'delete':
        if (!await _confirm(
          picked.length == 1 ? t('চ্যাটটি মুছবেন?', 'Delete this chat?') : t('${digits('${picked.length}', context.read<Prefs>())}টি চ্যাট মুছবেন?', 'Delete ${picked.length} chats?'),
          t('মুছুন', 'Delete'),
        )) {
          return;
        }
        clearSelection();
        await _run(() => Future.wait([for (final c in picked) chat.deleteConversation(c.id)]));
    }
  }

  Future<void> _homeAction(Chat chat, String action) async {
    final navigator = Navigator.of(context);
    switch (action) {
      case 'group':
        navigator.push(MaterialPageRoute(builder: (_) => const NewChatScreen(group: true)));
      case 'archived':
        navigator.push(MaterialPageRoute(builder: (_) => const ChatsScreen(archived: true)));
      case 'starred':
        navigator.push(MaterialPageRoute(builder: (_) => const StarredScreen()));
      case 'read':
        final unread = chat.ordered(archived: false).where((c) => c.unreadCount > 0 || c.markedUnread).toList();
        await _run(() => Future.wait([for (final c in unread) chat.markConversationRead(c.id)]));
      case 'select':
        final first = chat.ordered(archived: false).firstOrNull;
        if (first != null) setState(() => selected.add(first.id));
      case 'settings':
        navigator.push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    }
  }

  PreferredSizeWidget _selectionBar(Chat chat, Prefs prefs) {
    final t = prefs.t;
    final p = context.palette;
    final picked = _picked(chat);
    final now = DateTime.now();
    final allPinned = picked.isNotEmpty && picked.every((c) => c.pinned);
    final allMuted = picked.isNotEmpty && picked.every((c) => c.mutedUntil != null && DateTime.parse(c.mutedUntil!).isAfter(now));
    final anyUnread = picked.any((c) => c.unreadCount > 0 || c.markedUnread);
    final one = picked.length == 1 ? picked.first : null;
    final blocked = one?.peerId != null && chat.profiles[one!.peerId]?.blockedByMe == true;
    final canDelete = picked.every((c) => !c.isGroup || !c.active);
    return AppBar(
      backgroundColor: p.surface,
      leading: IconButton(tooltip: t('বাতিল', 'Cancel'), icon: const Icon(LucideIcons.x), onPressed: clearSelection),
      titleSpacing: 0,
      title: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
        child: Text(digits('${selected.length}', prefs), key: ValueKey(selected.length)),
      ),
      actions: [
        if (!widget.archived)
          IconButton(
            tooltip: allPinned ? t('পিন সরান', 'Unpin') : t('পিন করুন', 'Pin'),
            icon: Icon(allPinned ? LucideIcons.pinOff : LucideIcons.pin),
            onPressed: () => _pin(chat, picked),
          ),
        IconButton(
          tooltip: allMuted ? t('আনমিউট', 'Unmute') : t('মিউট', 'Mute'),
          icon: Icon(allMuted ? LucideIcons.bell : LucideIcons.bellOff),
          onPressed: () => _mute(chat, picked),
        ),
        IconButton(
          tooltip: widget.archived ? t('আর্কাইভ থেকে সরান', 'Unarchive') : t('আর্কাইভ', 'Archive'),
          icon: Icon(widget.archived ? LucideIcons.archiveRestore : LucideIcons.archive),
          onPressed: () => _archive(chat, picked),
        ),
        PopupMenuButton<String>(
          icon: const Icon(LucideIcons.ellipsisVertical),
          position: PopupMenuPosition.under,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          color: p.surface,
          onSelected: (action) => _more(chat, picked, action),
          itemBuilder: (_) {
            PopupMenuItem<String> item(String value, IconData icon, String label, {bool danger = false}) => PopupMenuItem(
                  value: value,
                  child: Row(children: [
                    Icon(icon, size: 19, color: danger ? p.danger : p.muted),
                    const SizedBox(width: 14),
                    Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: danger ? p.danger : p.text)),
                  ]),
                );
            return [
              anyUnread ? item('read', LucideIcons.mailOpen, t('পঠিত চিহ্নিত করুন', 'Mark as read')) : item('unread', LucideIcons.mail, t('অপঠিত চিহ্নিত করুন', 'Mark as unread')),
              item('all', LucideIcons.listChecks, t('সব নির্বাচন করুন', 'Select all')),
              if (one != null) item('info', one.isGroup ? LucideIcons.users : LucideIcons.user, one.isGroup ? t('গ্রুপের তথ্য', 'Group info') : t('কন্টাক্ট দেখুন', 'View contact')),
              if (one != null && !one.isGroup && one.peerId != null && !chat.isSelfChat(one))
                item('block', LucideIcons.ban, blocked ? t('আনব্লক করুন', 'Unblock') : t('ব্লক করুন', 'Block'), danger: !blocked),
              item('clear', LucideIcons.eraser, t('চ্যাট খালি করুন', 'Clear chat')),
              if (one != null && one.isGroup && one.active) item('exit', LucideIcons.logOut, t('গ্রুপ থেকে বের হন', 'Exit group'), danger: true),
              if (canDelete) item('delete', LucideIcons.trash2, t('চ্যাট মুছুন', 'Delete chat'), danger: true),
            ];
          },
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchFocus.dispose();
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<Chat>();
    final prefs = context.watch<Prefs>();
    final p = context.palette;
    final t = prefs.t;
    final rawQuery = search.text.trim();
    final query = rawQuery.toLowerCase().replaceFirst(RegExp(r'^@'), '');
    var list = chat.ordered(archived: widget.archived);
    if (!widget.archived && query.isNotEmpty) list = [...list, ...chat.ordered(archived: true)];
    if (filter == 'unread') list = list.where((c) => c.unreadCount > 0 || c.markedUnread).toList();
    if (filter == 'groups') list = list.where((c) => c.isGroup).toList();
    if (query.isNotEmpty) list = list.where((c) => chat.titleOf(c, you: t('আপনি', 'You')).toLowerCase().contains(query) || (chat.profiles[c.peerId]?.username.contains(query) ?? false)).toList();
    final archivedCount = widget.archived ? 0 : chat.ordered(archived: true).length;
    // Chats that disappeared (deleted, left) leave the selection.
    selected.removeWhere((id) => !chat.conversations.containsKey(id));

    return PopScope(
      canPop: widget.homeTabActive == false || (!selecting && !_searchFocus.hasFocus),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.homeTabActive == null) dismissLocalBackState();
      },
      child: Scaffold(
      appBar: selecting ? _selectionBar(chat, prefs) : AppBar(
        titleSpacing: widget.archived ? 0 : 20,
        title: widget.archived
            ? PageTitle(t('আর্কাইভ', 'Archived'))
            : Row(children: [
                const _TalkieWordmark(),
                const SizedBox(width: 10),
                ValueListenableBuilder(
                  valueListenable: realtime.state,
                  builder: (_, state, _) => switch (state) {
                    Connection.connected => const SizedBox.shrink(),
                    _ => Flexible(child: TextButton(
                      onPressed: () {
                        final socket = realtime.socket;
                        if (socket == null) { realtime.connect(); } else { socket.connect(); }
                        chat.loadConversations();
                      },
                      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
                      child: Text(state == Connection.connecting ? t('সংযোগ হচ্ছে…', 'Reconnecting…') : t('আবার চেষ্টা', 'Retry'),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12)),
                    )),
                  },
                ),
              ]),
        actions: widget.archived
            ? null
            : [
                BarButton(icon: LucideIcons.camera, tooltip: t('ক্যামেরা', 'Camera'), onPressed: () => openCameraShare(context)),
                _HomeMenu(onAction: (action) => _homeAction(chat, action)),
                const SizedBox(width: 12),
              ],
      ),
      floatingActionButton: widget.archived || selecting
          ? null
          : FloatingActionButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewChatScreen())),
              backgroundColor: Palette.fill[1],
              foregroundColor: Palette.onBrand,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              child: const Icon(LucideIcons.messageCirclePlus),
            ).animate().scale(delay: 200.ms, duration: 350.ms, curve: Curves.easeOutBack),
      body: RefreshIndicator(
        color: p.brand,
        onRefresh: chat.loadConversations,
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: search,
                focusNode: _searchFocus,
                onTapOutside: (_) => _searchFocus.unfocus(),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: t('খুঁজুন', 'Search'),
                  prefixIcon: const Icon(LucideIcons.search, size: 20),
                  suffixIcon: rawQuery.isEmpty ? null : IconButton(icon: const Icon(LucideIcons.x, size: 18), onPressed: () => setState(search.clear)),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.brand.withValues(alpha: 0.6), width: 1)),
                ),
              ),
            ),
          ),
          if (!widget.archived)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 44,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                  for (final (key, label) in [('all', t('সব', 'All')), ('unread', t('অপঠিত', 'Unread')), ('groups', t('গ্রুপ', 'Groups'))])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: filter == key,
                        onSelected: (_) => setState(() => filter = key),
                        showCheckmark: false,
                        labelStyle: TextStyle(fontWeight: FontWeight.w500, color: filter == key ? p.bg : p.muted),
                        selectedColor: p.text,
                        backgroundColor: p.surface2,
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                      ),
                    ),
                ]),
              ),
            ),
          if (archivedCount > 0 && query.isEmpty)
            SliverToBoxAdapter(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Icon(LucideIcons.archive, color: p.muted),
                title: Text(t('আর্কাইভ', 'Archived'), style: const TextStyle(fontWeight: FontWeight.w400)),
                trailing: Text(digits('$archivedCount', prefs), style: TextStyle(color: p.brand, fontWeight: FontWeight.w500)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatsScreen(archived: true))),
              ),
            ),
          if (!chat.ready)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
          else if (chat.loadFailed && chat.conversations.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(chat.conversationLoadError == 'hosting_verification'
                  ? t('এই নেটওয়ার্ক থেকে এখন Talkie-তে পৌঁছানো যাচ্ছে না। একটু পরে চেষ্টা করুন বা মোবাইল ডেটা ব্যবহার করুন।', blockedMessage)
                  : t('চ্যাট লোড হয়নি', 'Chats could not load')),
              TextButton(onPressed: chat.loadConversations, child: Text(t('আবার চেষ্টা করুন', 'Try again'))),
            ])))
          else if (list.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  EmptyState(
                    kind: query.isEmpty ? EmptyKind.chat : EmptyKind.search,
                    title: query.isEmpty ? t('এখনো কোনো চ্যাট নেই', 'No chats yet') : t('কিছু পাওয়া যায়নি', 'Nothing found'),
                  ),
                  if (!widget.archived && RegExp(r'^[a-z0-9._]{3,32}$').hasMatch(query))
                    TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NewChatScreen(initialQuery: rawQuery))),
                      child: Text(t('@$query খুঁজুন', 'Find @$query')),
                    ),
                ]).animate().fadeIn(duration: 300.ms),
              ),
            )
          else
            SliverList.builder(
              itemCount: list.length,
              itemBuilder: (context, i) {
                final c = list[i];
                return _ChatRow(
                  conversation: c,
                  selected: selected.contains(c.id),
                  selecting: selecting,
                  onTap: () => selecting ? toggle(c.id) : openThread(context, c.id),
                  onLongPress: () => toggle(c.id),
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ]),
      ),
      ),
    );
  }
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({required this.conversation, required this.selected, required this.selecting, required this.onTap, required this.onLongPress});
  final Conversation conversation;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final chat = context.read<Chat>();
    final prefs = context.read<Prefs>();
    final p = context.palette;
    final c = conversation;
    final self = chat.isSelfChat(c);
    final title = chat.titleOf(c, fallback: prefs.t('চ্যাট', 'Chat'), you: prefs.t('আপনি', 'You'));
    final last = c.last;
    final typing = chat.typingIn(c.id).where((u) => u != chat.me).toList();
    final unread = c.unreadCount > 0 || c.markedUnread;
    final muted = c.mutedUntil != null && DateTime.parse(c.mutedUntil!).isAfter(DateTime.now());
    final mine = last != null && last.senderId == chat.me && last.kind != 'system';
    final r = chat.receipts[c.id];
    final online = !self && c.peerId != null && chat.online[c.peerId] == true;

    final draft = typing.isEmpty && chat.activeId != c.id ? chat.drafts[c.id] : null;
    String line;
    if (draft != null) {
      line = draft.replaceAll(RegExp(r'\s+'), ' ');
    } else if (typing.isNotEmpty) {
      line = c.isGroup ? prefs.t('${chat.nameOf(typing.first)} লিখছেন…', '${chat.nameOf(typing.first)} is typing…') : prefs.t('লিখছেন…', 'typing…');
    } else {
      final who = c.isGroup && last != null && last.kind != 'system' && !mine ? '${chat.nameOf(last.senderId)}: ' : '';
      line = '$who${preview(last, chat, prefs)}';
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      color: selected ? p.brand.withValues(alpha: 0.12) : Colors.transparent,
      child: InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(children: [
          Stack(clipBehavior: Clip.none, children: [
            StatusRing(
              userId: selecting || c.isGroup || self ? null : c.peerId,
              onTap: selecting || chat.avatarOf(c) == null ? null : () => showProfilePhoto(context, name: title, url: chat.avatarOf(c)!),
              child: Avatar(name: title, url: chat.avatarOf(c), size: 51, group: c.isGroup && chat.avatarOf(c) == null),
            ),
            if (online && !selected)
              Positioned(
                right: 1,
                bottom: 1,
                child: Container(width: 14, height: 14, decoration: BoxDecoration(color: p.success, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 2.5))),
              ),
            Positioned(
              right: -2,
              bottom: -2,
              child: AnimatedScale(
                scale: selected ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutBack,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(gradient: p.gradient, shape: BoxShape.circle, border: Border.all(color: p.bg, width: 2)),
                  child: const Icon(LucideIcons.check, size: 13, color: Palette.onBrand),
                ),
              ),
            ),
          ]),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400, color: p.text))),
                if (last != null) Text(listTime(last.time, prefs), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: unread ? p.brand : p.subtle)),
              ]),
              const SizedBox(height: 3),
              Row(children: [
                if (draft != null) Text(prefs.t('খসড়া: ', 'Draft: '), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: p.danger)),
                if (mine && typing.isEmpty && draft == null) ...[Ticks(message: last, receipts: r, size: 16), const SizedBox(width: 3)],
                Expanded(
                  child: Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: typing.isNotEmpty ? p.brand : (unread ? p.text : p.muted)),
                  ),
                ),
                if (muted) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(LucideIcons.bellOff, size: 15, color: p.subtle)),
                if (c.pinned) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(LucideIcons.pin, size: 15, color: p.subtle)),
                if (unread)
                  Container(
                    margin: const EdgeInsets.only(left: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(gradient: muted ? null : p.gradient, color: muted ? p.subtle : null, borderRadius: BorderRadius.circular(99)),
                    child: Text(c.unreadCount > 0 ? digits('${c.unreadCount}', prefs) : '', style: TextStyle(color: muted ? Colors.white : Palette.onBrand, fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
              ]),
            ]),
          ),
        ]),
      ),
      ),
    );
  }
}

class _TalkieWordmark extends StatelessWidget {
  const _TalkieWordmark();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).brightness == Brightness.light ? Colors.black : context.palette.text;
    return Text(
      'Talkie',
      style: TextStyle(fontSize: 29, fontWeight: FontWeight.w700, letterSpacing: -1.1, color: color),
    );
  }
}

/// Sent / delivered / read ticks for my messages.
class Ticks extends StatelessWidget {
  const Ticks({super.key, required this.message, required this.receipts, this.size = 15, this.onBubble = false, this.color, this.background});
  final ChatMessage message;
  final Receipts? receipts;
  final double size;
  final bool onBubble;
  final Color? color;
  final Color? background;
  static const seenColor = Color(0xff28bde7);
  static const lightSeenColor = Color(0xff0894d4);
  static Color seenFor(Brightness mode) => mode == Brightness.light ? lightSeenColor : seenColor;
  static const outlineColor = Color(0xff06131e);
  static Color outlineFor(Color surface) =>
      surface.computeLuminance() < .13 ? Colors.white : outlineColor;

  static bool needsOutline(Color surface, {Color ink = seenColor}) {
    final ratio = (ink.computeLuminance() + .05) / (surface.computeLuminance() + .05);
    return ratio > 1 / 3 && ratio < 3;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final base = color ?? (onBubble ? Colors.white.withValues(alpha: 0.75) : p.subtle);
    if (message.local == 'sending') return Icon(LucideIcons.clock3, size: size - 2, color: base);
    if (message.local == 'failed') return Icon(LucideIcons.circleAlert, size: size, color: p.danger);
    final r = receipts;
    final read = r != null && !newer(message.id, r.read);
    final delivered = r != null && !newer(message.id, r.delivered);
    final t = context.read<Prefs>().t;
    final surface = background ?? p.surface;
    final seenInk = seenFor(Theme.of(context).brightness);
    return Semantics(
      label: read ? t('দেখেছেন', 'Seen') : delivered ? t('পৌঁছেছে', 'Delivered') : t('পাঠানো হয়েছে', 'Sent'),
      child: CustomPaint(
        size: Size.square(size),
        painter: _ReceiptPainter(
          color: read ? seenInk : base,
          doubleTick: read || delivered,
          outline: !read ? null : onBubble ? outlineColor
              : needsOutline(surface, ink: seenInk) ? outlineFor(surface) : null,
          seen: read,
        ),
      ),
    );
  }
}

class _ReceiptPainter extends CustomPainter {
  const _ReceiptPainter({required this.color, required this.doubleTick, required this.outline, required this.seen});
  final Color color;
  final Color? outline;
  final bool doubleTick, seen;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final path = doubleTick
        ? (Path()..moveTo(3, 12)..lineTo(7, 16)..lineTo(16.5, 6.5)
          ..moveTo(11.5, 14.5)..lineTo(13, 16)..lineTo(22.5, 6.5))
        : (Path()..moveTo(5, 12)..lineTo(9, 16)..lineTo(19, 6));
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (outline != null) canvas.drawPath(path, stroke..color = outline!..strokeWidth = 2.5);
    canvas.drawPath(path, stroke..color = color..strokeWidth = seen ? 1.8 : 2);
  }

  @override
  bool shouldRepaint(_ReceiptPainter oldDelegate) =>
      color != oldDelegate.color || doubleTick != oldDelegate.doubleTick || outline != oldDelegate.outline || seen != oldDelegate.seen;
}


/// The ⋮ menu on the Chats app bar.
class _HomeMenu extends StatelessWidget {
  const _HomeMenu({required this.onAction});
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.watch<Prefs>().t;
    final hasUnread = context.select<Chat, bool>((c) => c.unreadChats > 0);
    PopupMenuItem<String> item(String value, IconData icon, String label, {bool enabled = true}) => PopupMenuItem(
          value: value,
          enabled: enabled,
          child: Row(children: [
            Icon(icon, size: 19, color: enabled ? p.muted : p.subtle),
            const SizedBox(width: 14),
            Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: enabled ? p.text : p.subtle)),
          ]),
        );
    return PopupMenuButton<String>(
      tooltip: t('আরও', 'More'),
      position: PopupMenuPosition.under,
      offset: const Offset(0, 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      color: p.surface,
      onSelected: onAction,
      itemBuilder: (_) => [
        item('group', LucideIcons.users, t('নতুন গ্রুপ', 'New group')),
        item('archived', LucideIcons.archive, t('আর্কাইভ', 'Archived')),
        item('starred', LucideIcons.star, t('তারকাচিহ্নিত', 'Starred')),
        item('select', LucideIcons.listChecks, t('চ্যাট নির্বাচন করুন', 'Select chats')),
        item('read', LucideIcons.checkCheck, t('সব পঠিত করুন', 'Read all'), enabled: hasUnread),
        item('settings', LucideIcons.settings, t('সেটিংস', 'Settings')),
      ],
      child: BarButton(icon: LucideIcons.ellipsisVertical, tooltip: t('আরও', 'More')),
    );
  }
}


/// Like Messenger and WhatsApp: a coloured ring around someone who posted a status you haven't seen,
/// grey once you've seen it all. Tapping the photo opens their status.
class StatusRing extends StatelessWidget {
  const StatusRing({super.key, required this.userId, required this.child, this.onTap});
  final String? userId;
  final Widget child;

  /// What a tap does when there is no status to open, such as showing the photo full size.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final id = userId;
    final group = context.select<Statuses, StatusGroup?>((s) => id == null || s.muted.contains(id) ? null : s.groups.where((g) => g.ownerId == id).firstOrNull);
    if (group == null) return onTap == null ? child : GestureDetector(onTap: onTap, child: child);
    final fresh = !group.allViewed;
    final p = context.palette;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => StatusViewer(items: group.items))),
      child: Container(
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: fresh ? const SweepGradient(colors: [Color(0xFFF59E0B), Color(0xFFF97316), Color(0xFFEC4899), Color(0xFFF59E0B)]) : null,
          color: fresh ? null : p.border,
        ),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(shape: BoxShape.circle, color: p.bg),
          child: child,
        ),
      ),
    );
  }
}
