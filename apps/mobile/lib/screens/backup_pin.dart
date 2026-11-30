import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../chat/chat.dart';
import '../chat/history.dart';
import '../chat/models.dart';
import '../core/api.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Asks for a 6-digit PIN (twice when [confirm]). Returns null when cancelled.
Future<String?> askPin(BuildContext context, {required String title, bool confirm = false, String? action}) {
  return showDialog<String>(context: context, builder: (_) => _PinDialog(title: title, confirm: confirm, action: action));
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.title, required this.confirm, this.action});
  final String title;
  final bool confirm;
  final String? action;
  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final first = TextEditingController();
  final second = TextEditingController();
  String? error;

  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController controller, String label, {bool autofocus = false}) {
    final p = context.palette;
    return TextField(
      controller: controller,
      autofocus: autofocus,
      obscureText: true,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      maxLength: 6,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: const TextStyle(fontSize: 26, letterSpacing: 14, fontWeight: FontWeight.w800),
      decoration: InputDecoration(labelText: label, counterText: '', labelStyle: TextStyle(color: p.subtle)),
      onChanged: (_) => setState(() => error = null),
      onSubmitted: (_) => _done(),
    );
  }

  void _done() {
    final t = context.read<Prefs>().t;
    if (first.text.length != 6) {
      setState(() => error = t('৬ সংখ্যার PIN দিন', 'Enter 6 digits'));
      return;
    }
    if (widget.confirm && first.text != second.text) {
      setState(() => error = t('দুটি PIN মিলছে না', 'The PINs don’t match'));
      return;
    }
    Navigator.pop(context, first.text);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        _field(first, t('PIN', 'PIN'), autofocus: true),
        if (widget.confirm) ...[const SizedBox(height: 12), _field(second, t('আবার PIN দিন', 'Confirm PIN'))],
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('বাতিল', 'Cancel'))),
        FilledButton(onPressed: _done, child: Text(widget.action ?? t('ঠিক আছে', 'OK'))),
      ],
    );
  }
}

String pinErrorText(Object error, String Function(String, String) t) {
  if (error is ApiError) {
    final left = error.details?['attemptsLeft'];
    if (error.code == 'bad_request' && left is num && left > 0) {
      return t('PIN ভুল। আর ${left.toInt()} বার চেষ্টা করা যাবে।', 'Wrong PIN. ${left.toInt()} tries left.');
    }
    if (error.code == 'hosting_verification' || error.status == 0) return error.message == 'network' ? t('সংযোগ নেই। আবার চেষ্টা করুন।', 'No connection. Try again.') : error.message;
    if (error.code == 'forbidden' && error.message.contains('first signed-in device')) {
      return t('যে ডিভাইসে প্রথম সাইন ইন করেছিলেন, সেখান থেকে PIN সেট করুন।', 'Set the PIN on the device you signed in with first.');
    }
    return error.message;
  }
  if (error is FormatException) return t('রিকভারি কী মিলছে না।', 'That recovery key doesn’t match.');
  return t('সম্পূর্ণ হয়নি। আবার চেষ্টা করুন।', 'Could not finish. Try again.');
}

String _resultText(({int added, int unreadable}) result, String Function(String, String) t) => result.added > 0
    ? t('${result.added}টি বার্তা ফিরেছে', '${result.added} messages restored')
    : t('চ্যাট ব্যাকআপ চালু আছে', 'Chat backup is on');

/// Restores chats with the PIN, with progress and friendly errors. Returns true when restored.
Future<bool> restoreChatsWithPin(BuildContext context) async {
  final t = context.read<Prefs>().t;
  final chat = context.read<Chat>();
  final pin = await askPin(context, title: t('চ্যাট ফিরিয়ে আনুন', 'Restore chats'), action: t('ফিরিয়ে আনুন', 'Restore'));
  if (pin == null || !context.mounted) return false;
  final done = await _withProgress(context, () => restoreWithPin(chat, pin));
  if (!context.mounted) return false;
  if (done.error != null) {
    showMessage(context, pinErrorText(done.error!, t), error: true);
    return false;
  }
  showMessage(context, _resultText(done.value!, t));
  return true;
}

Future<bool> setBackupPin(BuildContext context, {required bool change}) async {
  final t = context.read<Prefs>().t;
  final chat = context.read<Chat>();
  String? current;
  if (change) {
    final old = await askPin(context, title: t('বর্তমান PIN', 'Current PIN'));
    if (old == null || !context.mounted) return false;
    final unlocked = await _withProgress(context, () => unlockPin(old));
    if (!context.mounted) return false;
    if (unlocked.error != null) {
      showMessage(context, pinErrorText(unlocked.error!, t), error: true);
      return false;
    }
    current = unlocked.value;
  }
  final pin = await askPin(context, title: change ? t('নতুন PIN', 'New PIN') : t('ব্যাকআপ PIN সেট করুন', 'Set a backup PIN'), confirm: true, action: t('সেভ', 'Save'));
  if (pin == null || !context.mounted) return false;
  final done = await _withProgress(context, () => setupPin(chat, pin, currentCode: current));
  if (!context.mounted) return false;
  if (done.error is FormatException && current == null) {
    // An older account backup made with a recovery key: ask for that key once to move it under the PIN.
    final key = await _askRecoveryKey(context);
    if (key == null || !context.mounted) return false;
    final retried = await _withProgress(context, () => setupPin(chat, pin, currentCode: key));
    if (!context.mounted) return false;
    if (retried.error != null) {
      showMessage(context, pinErrorText(retried.error!, t), error: true);
      return false;
    }
  } else if (done.error != null) {
    showMessage(context, pinErrorText(done.error!, t), error: true);
    return false;
  }
  showMessage(context, t('PIN সেট হয়েছে। চ্যাট ব্যাকআপ চালু আছে।', 'PIN saved. Chat backup is on.'));
  return true;
}

Future<String?> _askRecoveryKey(BuildContext context) {
  final t = context.read<Prefs>().t;
  var value = '';
  return showDialog<String>(context: context, builder: (dialog) => AlertDialog(
    title: Text(t('আগের রিকভারি কী', 'Your recovery key')),
    content: TextField(
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: const InputDecoration(hintText: 'TK1.…'),
      onChanged: (text) => value = text.trim(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t('বাতিল', 'Cancel'))),
      FilledButton(onPressed: () => Navigator.pop(dialog, value.isEmpty ? null : value), child: Text(t('চালিয়ে যান', 'Continue'))),
    ],
  ));
}

Future<({T? value, Object? error})> _withProgress<T>(BuildContext context, Future<T> Function() work) async {
  final t = context.read<Prefs>().t;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(content: Row(children: [
        const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(width: 18),
        Expanded(child: Text(t('চ্যাট সুরক্ষিত হচ্ছে…', 'Securing your chats…'))),
      ])),
    ),
  ));
  try {
    return (value: await work(), error: null);
  } catch (error) {
    return (value: null, error: error);
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

/// The chat backup rows in Settings → Devices / Chat recovery.
class BackupPinSection extends StatefulWidget {
  const BackupPinSection({super.key, this.onChanged});
  final VoidCallback? onChanged;
  @override
  State<BackupPinSection> createState() => _BackupPinSectionState();
}

class _BackupPinSectionState extends State<BackupPinSection> {
  PinStatus? status;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final next = await pinStatus();
      if (mounted) setState(() { status = next; failed = false; });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _after(Future<bool> action) async {
    if (await action) widget.onChanged?.call();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final s = status;
    if (s == null) {
      return ListTile(
        leading: Icon(LucideIcons.shieldCheck, color: p.brand),
        title: Text(t('চ্যাট ব্যাকআপ', 'Chat backup')),
        trailing: failed
            ? TextButton(onPressed: _load, child: Text(t('আবার চেষ্টা', 'Retry')))
            : const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (!s.isSet) {
      return ListTile(
        leading: Icon(LucideIcons.shieldCheck, color: p.brand),
        title: Text(t('ব্যাকআপ PIN সেট করুন', 'Set a backup PIN'), style: const TextStyle(fontWeight: FontWeight.w700)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => s.canManage
            ? _after(setBackupPin(context, change: false))
            : showMessage(context, t('যে ডিভাইসে প্রথম সাইন ইন করেছিলেন, সেখান থেকে PIN সেট করুন।', 'Set the PIN on the device you signed in with first.'), error: true),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
        leading: Icon(LucideIcons.history, color: p.brand),
        title: Text(t('PIN দিয়ে চ্যাট ফিরিয়ে আনুন', 'Restore chats with PIN'), style: const TextStyle(fontWeight: FontWeight.w700)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _after(restoreChatsWithPin(context)),
      ),
      if (s.canManage)
        ListTile(
          leading: Icon(LucideIcons.keyRound, color: p.muted),
          title: Text(t('PIN বদলান', 'Change PIN')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _after(setBackupPin(context, change: true)),
        ),
    ]);
  }
}

/// Once per device: offers PIN restore on a newly linked device, or a backup PIN on the first device.
Future<void> offerChatBackup(BuildContext context) async {
  const storage = FlutterSecureStorage();
  final chat = context.read<Chat>();
  final deviceId = chat.session.deviceId;
  if (deviceId == null) return;
  final flag = 'backup-offer:$deviceId';
  try {
    if (await storage.read(key: flag) != null) return;
    final status = await pinStatus();
    if (!context.mounted) return;
    final t = context.read<Prefs>().t;
    if (status.isSet) {
      final devices = (await api.get('/auth/devices'))['devices'] as List;
      final current = devices.cast<Json>().where((d) => d['current'] == true).firstOrNull;
      final linked = DateTime.tryParse(current?['createdAt'] as String? ?? '');
      await storage.write(key: flag, value: '1');
      if (!context.mounted || linked == null || DateTime.now().difference(linked) > const Duration(days: 1)) return;
      final go = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
        icon: const Icon(LucideIcons.history),
        title: Text(t('আগের চ্যাট ফিরিয়ে আনবেন?', 'Restore your chats?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('পরে', 'Later'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('PIN দিন', 'Enter PIN'))),
        ],
      ));
      if (go == true && context.mounted) await restoreChatsWithPin(context);
    } else if (status.canManage) {
      await storage.write(key: flag, value: '1');
      if (!context.mounted) return;
      final go = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
        icon: const Icon(LucideIcons.shieldCheck),
        title: Text(t('চ্যাট ব্যাকআপ চালু করবেন?', 'Turn on chat backup?')),
        content: Text(t('নতুন ফোনে শুধু PIN দিয়েই আগের চ্যাট ফিরে পাবেন।', 'Get your chats back on a new phone with just a PIN.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('পরে', 'Later'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('PIN সেট করুন', 'Set PIN'))),
        ],
      ));
      if (go == true && context.mounted) await setBackupPin(context, change: false);
    }
  } catch (_) {}
}
