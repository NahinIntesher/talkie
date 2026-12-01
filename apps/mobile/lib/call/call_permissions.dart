import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../core/chat_bubbles.dart';
import '../core/prefs.dart';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Whether incoming calls can take the whole screen: over the lock screen (full-screen permission)
/// and while the phone is in use (display over other apps).
Future<({bool fullScreen, bool overlay})> callScreenStatus() async {
  if (!_android) return (fullScreen: true, overlay: true);
  try {
    final status = await bubbleChannel.invokeMapMethod<String, bool>('callScreen');
    return (fullScreen: status?['fullScreen'] ?? true, overlay: status?['overlay'] ?? true);
  } catch (_) {
    return (fullScreen: true, overlay: true);
  }
}

Future<void> _waitForReturn() {
  final done = Completer<void>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(onResume: () {
    listener.dispose();
    if (!done.isCompleted) done.complete();
  });
  return done.future.timeout(const Duration(minutes: 3), onTimeout: listener.dispose);
}

/// Opens Android's pages for whatever is still missing, one after another.
Future<bool> allowFullScreenCalls() async {
  var status = await callScreenStatus();
  for (final kind in ['fullScreen', 'overlay']) {
    final missing = kind == 'fullScreen' ? !status.fullScreen : !status.overlay;
    if (!missing) continue;
    await bubbleChannel.invokeMethod<void>('callScreenSettings', {'kind': kind}).catchError((Object _) {});
    await _waitForReturn();
    status = await callScreenStatus();
  }
  return status.fullScreen && status.overlay;
}

/// Once after sign-in: ask, like WhatsApp, to show incoming calls full screen.
Future<void> offerFullScreenCalls(BuildContext context) async {
  if (!_android) return;
  const storage = FlutterSecureStorage();
  const flag = 'talkie.callScreenOffered';
  try {
    if (await storage.read(key: flag) != null) return;
    final status = await callScreenStatus();
    if (status.fullScreen && status.overlay) return;
    await storage.write(key: flag, value: '1');
    if (!context.mounted) return;
    final t = context.read<Prefs>().t;
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        icon: const Icon(LucideIcons.phoneIncoming, size: 32),
        title: Text(t('পুরো স্ক্রিনে কল দেখান', 'Show calls full screen')),
        content: Text(t(
          'ফোন লক থাকলে বা অন্য অ্যাপ খোলা থাকলেও কল এলে Talkie পুরো স্ক্রিনে দেখাবে।',
          'Incoming calls open full screen, even on the lock screen or over other apps.',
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
