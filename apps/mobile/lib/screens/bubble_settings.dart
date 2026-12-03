import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../core/chat_bubbles.dart';
import '../core/prefs.dart';
import '../core/session.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

Future<bool> enableBubbles(BuildContext context, String? device) async {
  final t = context.read<Prefs>().t;
  final status = await bubbleStatus(device);
  if (!status.supported || !context.mounted) return false;
  try {
    if (!status.notifications &&
        !(await Permission.notification.request()).isGranted) {
      if (!context.mounted) return false;
      await _settingsDialog(
        context,
        t('নোটিফিকেশনের অনুমতি দিন', 'Allow notifications'),
        t(
          'চ্যাট বাবলের জন্য Talkie-এর নোটিফিকেশন চালু করুন।',
          'Allow Talkie notifications to use chat bubbles.',
        ),
        openAppSettings,
      );
      return false;
    }
    if (!context.mounted) return false;
    await setChatBubbles(device, true);
    if (!context.mounted) return false;
    if (status.allowed) return true;
    await _settingsDialog(
      context,
      t('চ্যাট বাবল চালু করুন', 'Allow chat bubbles'),
      t(
        'Android সেটিংসে Talkie-এর জন্য সব কথোপকথন অথবা বেছে নেওয়া কথোপকথন অনুমোদন করুন।',
        'In Android settings, allow bubbles for all Talkie conversations or choose individual conversations.',
      ),
      () => bubbleChannel.invokeMethod<void>('settings'),
    );
    return false;
  } catch (_) {
    if (context.mounted) {
      showMessage(
        context,
        t('চ্যাট বাবল চালু করা যায়নি।', 'Could not enable chat bubbles.'),
        error: true,
      );
    }
    return false;
  }
}

Future<void> _settingsDialog(
  BuildContext context,
  String title,
  String description,
  Future<dynamic> Function() settings,
) async {
  final t = context.read<Prefs>().t;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: Text(description),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(t('পরে', 'Later')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(t('Android সেটিংস', 'Android settings')),
        ),
      ],
    ),
  );
  if (confirmed == true && context.mounted) await settings();
}

class BubbleSettingsRow extends StatefulWidget {
  const BubbleSettingsRow({super.key});

  @override
  State<BubbleSettingsRow> createState() => _BubbleSettingsRowState();
}

class _BubbleSettingsRowState extends State<BubbleSettingsRow>
    with WidgetsBindingObserver {
  BubbleStatus? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    floatingModeChanges.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    floatingModeChanges.removeListener(_refresh);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final status = await bubbleStatus(context.read<Session>().deviceId);
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null || !status.supported) return const SizedBox.shrink();
    final t = context.watch<Prefs>().t;
    final ready = status.notifications && status.allowed;
    return Column(
      children: [
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          secondary: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: const Color(0xFF06B6D4), borderRadius: BorderRadius.circular(10)),
            child: const Icon(LucideIcons.messageCircle, size: 18, color: Colors.white),
          ),
          title: Text(t('চ্যাট বাবল', 'Chat bubbles'), style: TextStyle(fontWeight: FontWeight.w700, color: context.palette.text)),
          subtitle: Text(t('Android-এর নিজস্ব বাবল', "Android's own bubbles"), style: TextStyle(color: context.palette.subtle, fontSize: 12.5)),
          value: status.enabled,
          onChanged: _busy
              ? null
              : (enabled) async {
                  setState(() => _busy = true);
                  try {
                    final device = context.read<Session>().deviceId;
                    if (enabled) {
                      await enableBubbles(context, device);
                    } else {
                      await setChatBubbles(device, false);
                    }
                  } catch (_) {
                    if (context.mounted) {
                      showMessage(
                        context,
                        t(
                          'সেটিংস বদলানো যায়নি।',
                          'Could not update bubble settings.',
                        ),
                        error: true,
                      );
                    }
                  } finally {
                    if (mounted) {
                      setState(() => _busy = false);
                      await _refresh();
                    }
                  }
                },
        ),
        if (status.enabled && !ready)
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: Text(t('Android সেটিংস খুলুন', 'Open Android settings')),
            onTap: () =>
                enableBubbles(context, context.read<Session>().deviceId),
          ),
      ],
    );
  }
}

/// Messenger-style chat heads: round photos that float over other apps when a message comes in.
/// Turning it on explains why Android asks, then opens "Display over other apps" for Talkie.
class ChatHeadsRow extends StatefulWidget {
  const ChatHeadsRow({super.key});

  @override
  State<ChatHeadsRow> createState() => _ChatHeadsRowState();
}

class _ChatHeadsRowState extends State<ChatHeadsRow> with WidgetsBindingObserver {
  ChatHeadStatus? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    floatingModeChanges.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    floatingModeChanges.removeListener(_refresh);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final status = await chatHeadStatus(context.read<Session>().deviceId);
    if (mounted) setState(() => _status = status);
  }

  Future<void> _turnOn() async {
    final device = context.read<Session>().deviceId;
    await setChatHeads(device, true);
    final status = await chatHeadStatus(device);
    if (status.permission || !mounted) return;
    final go = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (sheet) => const _HeadsPermissionSheet());
    if (go == true) await openChatHeadPermission();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null || !status.supported) return const SizedBox.shrink();
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final on = status.enabled;
    return Column(children: [
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        secondary: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: const Color(0xFF8B5CF6), borderRadius: BorderRadius.circular(10)),
          child: const Icon(LucideIcons.messageCircleHeart, size: 18, color: Colors.white),
        ),
        title: Text(t('চ্যাট হেড', 'Chat heads'), style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
        subtitle: Text(t('অন্য অ্যাপের উপর গোল ছবিতে নতুন মেসেজ', 'New messages as round photos over other apps'),
            style: TextStyle(color: p.subtle, fontSize: 12.5)),
        value: on,
        onChanged: _busy
            ? null
            : (enable) async {
                setState(() => _busy = true);
                try {
                  if (enable) {
                    await _turnOn();
                  } else {
                    await setChatHeads(context.read<Session>().deviceId, false);
                  }
                } catch (_) {
                  if (context.mounted) showMessage(context, t('সেটিংস বদলানো যায়নি।', 'Could not update this setting.'), error: true);
                } finally {
                  if (mounted) {
                    setState(() => _busy = false);
                    await _refresh();
                  }
                }
              },
      ),
      if (status.enabled && !status.permission)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          leading: Icon(LucideIcons.layers, color: p.brand),
          title: Text(t('অন্য অ্যাপের উপর দেখানোর অনুমতি দিন', 'Allow display over other apps'),
              style: TextStyle(fontWeight: FontWeight.w700, color: p.brand)),
          onTap: openChatHeadPermission,
        ),
    ]);
  }
}

/// What chat heads look like and why Android asks, before the system screen opens.
class _HeadsPermissionSheet extends StatelessWidget {
  const _HeadsPermissionSheet();

  @override
  Widget build(BuildContext context) {
    final t = context.read<Prefs>().t;
    final p = context.palette;
    Widget head(Color color, double size) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 14, offset: const Offset(0, 6))],
          ),
          child: Icon(LucideIcons.user, color: Colors.white, size: size * 0.45),
        );
    Widget step(String n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: p.brandSoft, shape: BoxShape.circle),
              child: Text(n, style: TextStyle(color: p.brand, fontWeight: FontWeight.w800, fontSize: 13)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: TextStyle(color: p.text, fontWeight: FontWeight.w600, height: 1.3))),
          ]),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Container(
            height: 150,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(colors: [p.brand.withValues(alpha: 0.18), const Color(0xFF8B5CF6).withValues(alpha: 0.18)]),
            ),
            child: Stack(children: [
              Positioned(right: 30, top: 34, child: head(const Color(0xFF0EA5E9), 62)),
              Positioned(right: 22, top: 26, child: head(const Color(0xFF8B5CF6), 62)),
              Positioned(
                right: 16,
                top: 20,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFFEF4444), borderRadius: BorderRadius.circular(99), border: Border.all(color: Colors.white, width: 2)),
                  child: const Text('2', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11)),
                ),
              ),
              Positioned(
                left: 20,
                right: 110,
                top: 48,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Container(height: 9, width: 70, decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(9))),
                    const SizedBox(height: 7),
                    Container(height: 8, decoration: BoxDecoration(color: const Color(0xFFCBD5E1), borderRadius: BorderRadius.circular(9))),
                  ]),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 18),
          Text(t('চ্যাট হেড চালু করুন', 'Turn on chat heads'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: p.text)),
          const SizedBox(height: 6),
          Text(
            t('নতুন মেসেজ এলে পাঠানো মানুষের ছবি গোল হয়ে স্ক্রিনের পাশে ভাসবে। ট্যাপ করলে চ্যাট খুলবে, নিচের ✕-এ টেনে আনলে বন্ধ হবে।',
                "When a message arrives, the sender's photo floats at the edge of your screen. Tap it to open the chat, drag it to ✕ to close."),
            style: TextStyle(color: p.muted, height: 1.4),
          ),
          const SizedBox(height: 16),
          step('1', t('পরের স্ক্রিনে Talkie খুঁজুন', 'On the next screen, find Talkie')),
          step('2', t('"অন্য অ্যাপের উপর দেখান" চালু করুন', 'Turn on "Display over other apps"')),
          step('3', t('ফিরে আসুন, চ্যাট হেড চালু থাকবে', 'Come back, chat heads will be on')),
          const SizedBox(height: 8),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: () => Navigator.pop(context, true),
            child: Text(t('অনুমতি দিন', 'Allow'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('এখন না', 'Not now'))),
        ]),
      ),
    );
  }
}
