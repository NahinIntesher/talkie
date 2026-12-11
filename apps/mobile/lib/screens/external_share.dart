import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../chat/media.dart';
import '../chat/models.dart';
import '../core/prefs.dart';
import '../ui/widgets.dart';

Future<void> shareOutsideTalkie(BuildContext context, ChatMessage message, {Json? attachment}) async {
  final t = context.read<Prefs>().t;
  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  final items = attachment == null ? message.attachments : [attachment];
  try {
    final files = <XFile>[];
    final names = <String>[];
    for (final item in items) {
      final file = await Media.openNamed(item);
      if (!context.mounted) return;
      files.add(XFile(file.path, mimeType: item['mime'] as String?));
      names.add((item['name'] as String? ?? 'attachment').replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_'));
    }
    final text = message.text?.trim();
    if (!context.mounted || (files.isEmpty && (text == null || text.isEmpty))) return;
    await SharePlus.instance.share(ShareParams(
      text: text?.isNotEmpty == true ? text : null,
      files: files.isEmpty ? null : files,
      fileNameOverrides: files.isEmpty ? null : names,
      sharePositionOrigin: origin,
    ));
  } catch (_) {
    if (context.mounted) showMessage(context, t('শেয়ার করা যায়নি। আবার চেষ্টা করুন।', 'Couldn’t share. Try again.'), error: true);
  }
}
