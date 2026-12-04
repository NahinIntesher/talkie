import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../core/chat_bubbles.dart';
import '../core/prefs.dart';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Whether Android can open a ringing call over the lock screen.
Future<bool> callScreenStatus() async {
  if (!_android) return true;
  try {
    final status = await bubbleChannel.invokeMapMethod<String, bool>('callScreen');
    return status?['fullScreen'] == true;
  } catch (_) {
    return true;
  }
}

/// Opens the exact Android permission screen and checks again when the user returns.
Future<bool> allowFullScreenCalls() async {
  if (await callScreenStatus()) return true;
  final resumed = Completer<void>();
  final listener = AppLifecycleListener(onResume: () {
    if (!resumed.isCompleted) resumed.complete();
  });
  try {
    await bubbleChannel.invokeMethod<void>('callScreenSettings');
    await resumed.future.timeout(const Duration(minutes: 3));
  } catch (_) {
    return false;
  } finally {
    listener.dispose();
  }
  return callScreenStatus();
}

/// Once after sign-in: ask, like WhatsApp, to show incoming calls full screen.
Future<void> offerFullScreenCalls(BuildContext context) async {
  if (!_android) return;
  const storage = FlutterSecureStorage();
  const flag = 'talkie.callScreenSetupV2';
  try {
    if (await storage.read(key: flag) != null) return;
    final status = await callScreenStatus();
    if (status) return;
    await storage.write(key: flag, value: '1');
    if (!context.mounted) return;
    final t = context.read<Prefs>().t;
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        icon: const Icon(LucideIcons.phoneIncoming, size: 32),
        title: Text(t('পুরো স্ক্রিনে কল দেখান', 'Show calls full screen')),
        content: Text(t(
          'লক স্ক্রিনে কল এলে সরাসরি ধরতে Android-এর পুরো-স্ক্রিন কল অনুমতি দিন। অন্য অ্যাপ খোলা থাকলে কল ব্যানারে দেখা যাবে।',
          'Allow full-screen alerts to answer calls from the lock screen. While using another app, incoming calls appear as a banner.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('পরে', 'Not now'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('চালু করুন', 'Turn on'))),
        ],
      ),
    );
    if (go == true) await allowFullScreenCalls();
  } catch (_) {}
}
