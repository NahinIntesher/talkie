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
  const BubbleSettingsRow({super.key, this.highlight = false});

  /// Scrolls to this row and marks it until bubbles are turned on.
  final bool highlight;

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

  final _rowKey = GlobalKey();
  bool _shown = false;

  Future<void> _refresh() async {
    final status = await bubbleStatus(context.read<Session>().deviceId);
    if (mounted) setState(() => _status = status);
    if (widget.highlight && !_shown && status.supported) {
      _shown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final row = _rowKey.currentContext;
        if (row != null) Scrollable.ensureVisible(row, duration: const Duration(milliseconds: 350), alignment: 0.4);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null || !status.supported) return const SizedBox.shrink();
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final ready = status.notifications && status.allowed;
    final marked = widget.highlight && !(status.enabled && ready);
    return AnimatedContainer(
      key: _rowKey,
      duration: const Duration(milliseconds: 250),
      margin: marked ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4) : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: marked ? p.brandSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: marked ? p.brand.withValues(alpha: 0.55) : Colors.transparent, width: 1.5),
      ),
      child: Column(
      children: [
        if (marked)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
            child: Row(children: [
              Icon(LucideIcons.info, size: 16, color: p.brand),
              const SizedBox(width: 8),
              Expanded(child: Text(
                status.enabled
                    ? t('বাবলে চ্যাট খুলতে Android সেটিংসে অনুমতি দিন', 'Allow bubbles in Android settings to open chats as bubbles')
                    : t('বাবলে চ্যাট খুলতে চ্যাট বাবল চালু করুন', 'Turn on chat bubbles to open chats as bubbles'),
                style: TextStyle(color: p.brand, fontWeight: FontWeight.w700, fontSize: 13),
              )),
            ]),
          ),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          secondary: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: const Color(0xFF06B6D4), borderRadius: BorderRadius.circular(10)),
            child: const Icon(LucideIcons.messageCircle, size: 18, color: Colors.white),
          ),
          title: Text(t('চ্যাট বাবল', 'Chat bubbles'), style: TextStyle(fontWeight: FontWeight.w700, color: context.palette.text)),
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
    ),
    );
  }
}
