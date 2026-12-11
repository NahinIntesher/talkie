import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../call/calls.dart';
import '../call/call_overlay.dart';
import '../call/call_permissions.dart';
import '../call/calls_screen.dart';
import '../chat/chat.dart';
import '../chat/link_preview.dart';
import '../core/prefs.dart';
import '../core/chat_bubbles.dart';
import '../meet/meet_screen.dart';
import '../status/status.dart';
import '../status/status_screen.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'backup_pin.dart';
import 'chat_picker.dart';
import 'chats.dart';
import 'thread.dart';
import '../core/push.dart';
import '../core/notification_reply.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _meetLink = MethodChannel('talkie/meet-link');
  static const _sharedText = MethodChannel('talkie/shared-text');
  bool takingShare = false;
  int tab = 0;
  final chatsKey = GlobalKey<ChatsScreenState>();
  final replies = ReplyListener();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final chat = context.read<Chat>();
    chat.start();
    chat.onRead = (id) => unawaited(push.clearConversation(id, device: chat.session.deviceId));
    replies.start(chat);
    context.read<Calls>();
    context.read<Statuses>();
    // Push notifications: register this device, and open the chat whose notification was tapped.
    push.openConversation.addListener(_openFromPush);
    if (bubblePlatform) {
      _sharedText.setMethodCallHandler((event) async {
        if (event.method == 'available') await _openIncomingShare();
      });
      _meetLink.setMethodCallHandler((event) async {
        if (event.method == 'available') await _openMeetLink();
      });
      bubbleChannel.setMethodCallHandler((event) async {
        if (event.method == 'openChat') await _openFromBubble();
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _openFromPush();
      unawaited(_openFromBubble());
      unawaited(_openMeetLink());
      unawaited(() async {
        final calls = context.read<Calls>();
        await push.register(device: chat.session.deviceId, openChat: () => chat.activeId, incoming: calls.checkIncoming);
        if (!mounted) return;
        await _openIncomingShare();
        if (!mounted) return;
        await offerFullScreenCalls(context);
        if (mounted) await offerChatBackup(context);
      }());
    });
    callHook = (context, conversation, video) async {
      final error = await context.read<Calls>().start(conversation.id, video);
      if (error != null && context.mounted) showMessage(context, error, error: true);
    };
  }

  Future<bool> _openIncomingShare() async {
    if (!bubblePlatform || !mounted || takingShare) return false;
    takingShare = true;
    var handled = false;
    try {
      final text = await _sharedText.invokeMethod<String>('take').catchError((Object _) => null);
      if (text == null || !mounted) return false;
      handled = true;
      final t = context.read<Prefs>().t;
      final chat = context.read<Chat>();
      final recipients = await pickChats(context, title: t('টকিতে শেয়ার করুন', 'Share to Talkie'), preview: text, sendableOnly: true);
      if (recipients == null || !mounted) return true;
      final url = previewUrl(text);
      final preview = url == null ? null : await fetchLinkPreview(text, url);
      if (!mounted) return true;
      final results = await Future.wait(recipients.map((conversation) async {
        try {
          await chat.sendText(conversation.id, text, linkPreview: preview, omitLinkPreview: url != null && preview == null);
          return true;
        } catch (_) { return false; }
      }));
      if (mounted) {
        final sent = results.where((ok) => ok).length;
        showMessage(context, sent == recipients.length ? t('শেয়ার করা হয়েছে', 'Shared to Talkie')
            : t('$sent/${recipients.length}টি চ্যাটে পাঠানো হয়েছে', 'Shared to $sent of ${recipients.length} chats'), error: sent == 0);
      }
      return true;
    } finally {
      takingShare = false;
      if (handled && mounted) unawaited(_openIncomingShare());
    }
  }

  Future<void> _openMeetLink() async {
    if (!bubblePlatform || !mounted) return;
    final code = await _meetLink.invokeMethod<String>('take').catchError((Object _) => null);
    if (code == null || !mounted) return;
    final hub = context.read<MeetingHub>();
    if (hub.current != null && hub.current!.code != code) {
      final t = context.read<Prefs>().t;
      showMessage(context, t('নতুন মিটিং খুলতে চলমান মিটিং থেকে বের হোন।', 'Leave your current meeting to open another one.'));
      return;
    }
    setState(() => tab = 3);
    await hub.open(Navigator.of(context), code);
  }

  Future<void> _openFromBubble() async {
    if (!bubblePlatform || !mounted) return;
    final target = await bubbleChannel.invokeMapMethod<String, String>('takeOpen').catchError((Object _) => null);
    if (!mounted || target == null || target['device'] != context.read<Chat>().session.deviceId) return;
    final id = target['conversation'];
    if (!validBubbleId(id)) return;
    setState(() => tab = 0);
    if (context.read<Chat>().activeId != id) openThread(context, id!);
  }

  void _openFromPush() {
    final target = push.openConversation.value;
    if (target == null || !mounted) return;
    push.openConversation.value = null;
    final id = target.conversation;
    setState(() => tab = 0);
    final chat = context.read<Chat>();
    if (chat.activeId == id) {
      unawaited(chat.open(id).catchError((_) {}));
    } else {
      openThread(context, id, focusMessageId: target.message);
    }
  }

  @override
  void dispose() {
    if (bubblePlatform) _sharedText.setMethodCallHandler(null);
    if (bubblePlatform) _meetLink.setMethodCallHandler(null);
    if (bubblePlatform) bubbleChannel.setMethodCallHandler(null);
    replies.close();
    push.openConversation.removeListener(_openFromPush);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final chat = context.read<Chat>();
    if (state == AppLifecycleState.resumed) {
      chat.resumed();
      replies.flush(chat);
      final calls = context.read<Calls>();
      calls.checkIncoming();
      push.register(device: chat.session.deviceId, openChat: () => chat.activeId, incoming: calls.checkIncoming, requestPermission: false);
    } else if (state == AppLifecycleState.paused) {
      chat.appVisible = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final unread = context.select<Chat, int>((c) => c.unreadChats);
    final p = context.palette;
    final freshStatus = context.select<Statuses, bool>((s) => s.groups.any((g) => !g.allViewed && !s.muted.contains(g.ownerId)));
    final pages = [ChatsScreen(key: chatsKey, homeTabActive: tab == 0), const StatusScreen(), const CallsScreen(), MeetScreen(active: tab == 3)];
    final ongoing = context.select<Calls, bool>((c) => c.phase != null) || context.select<MeetingHub, bool>((h) => h.current?.room != null);
    return PopScope(canPop: !ongoing, onPopInvokedWithResult: (popped, _) {
      if (popped || (tab == 0 && (chatsKey.currentState?.dismissLocalBackState() ?? false))) return;
      if (ongoing) CallOverlay.native.invokeMethod<void>('background');
    }, child: Scaffold(
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: p.surface,
          indicatorColor: p.brandSoft,
          labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(fontSize: 12, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600, color: s.contains(WidgetState.selected) ? p.brand : p.subtle)),
          iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? p.brand : p.subtle, size: 24)),
        ),
        child: NavigationBar(
          selectedIndex: tab,
          height: 68,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: [
            NavigationDestination(
              icon: Badge(isLabelVisible: unread > 0, label: Text(digits('$unread', prefs)), backgroundColor: p.brand, child: const Icon(LucideIcons.messageCircle)),
              label: prefs.t('চ্যাট', 'Chats'),
            ),
            NavigationDestination(
              icon: Badge(isLabelVisible: freshStatus, smallSize: 8, backgroundColor: p.accent, child: const Icon(LucideIcons.circleDashed)),
              label: prefs.t('স্ট্যাটাস', 'Status'),
            ),
            NavigationDestination(icon: const Icon(LucideIcons.phone), label: prefs.t('কল', 'Calls')),
            NavigationDestination(icon: const Icon(LucideIcons.video), label: prefs.t('মিট', 'Meet')),
          ],
        ),
      ),
    ));
  }
}
