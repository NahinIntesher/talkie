import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Where call audio plays: the phone's earpiece, its speaker, or a headset / Bluetooth device.
bool isExternalOutput(String? id) => id != null && id != 'speaker' && id != 'earpiece';

IconData outputIcon(String? id, {required bool speakerOn}) {
  if (id == 'bluetooth' || (id?.contains('bluetooth') ?? false)) return LucideIcons.bluetooth;
  if (isExternalOutput(id)) return LucideIcons.headphones;
  return speakerOn ? LucideIcons.volume2 : LucideIcons.ear;
}

/// WhatsApp-style audio button: with only the phone it switches speaker ⇄ earpiece; with headphones or
/// Bluetooth connected it lists every output and plays through the one picked.
Future<void> chooseAudioOutput(
  BuildContext context, {
  required String? current,
  required bool speakerOn,
  required Future<void> Function() toggleSpeaker,
  required Future<void> Function(MediaDevice device) select,
}) async {
  final List<MediaDevice> outputs;
  try {
    outputs = await Hardware.instance.audioOutputs();
  } catch (_) {
    await toggleSpeaker();
    return;
  }
  if (!context.mounted) return;
  if (!outputs.any((d) => isExternalOutput(d.deviceId))) {
    await toggleSpeaker();
    return;
  }
  final t = context.read<Prefs>().t;
  final active = current ?? (speakerOn ? 'speaker' : 'earpiece');
  String label(MediaDevice d) => switch (d.deviceId) {
        'speaker' => t('স্পিকার', 'Speaker'),
        'earpiece' => t('ফোন', 'Phone'),
        'wired-headset' => d.label.isNotEmpty && d.label != d.deviceId ? d.label : t('হেডফোন', 'Headphones'),
        'bluetooth' => d.label.isNotEmpty && d.label != d.deviceId ? d.label : 'Bluetooth',
        _ => d.label.isNotEmpty ? d.label : t('অডিও ডিভাইস', 'Audio device'),
      };
  final order = {'bluetooth': 0, 'wired-headset': 1, 'earpiece': 2, 'speaker': 3};
  final sorted = [...outputs]..sort((a, b) => (order[a.deviceId] ?? 0).compareTo(order[b.deviceId] ?? 0));
  final picked = await showModalBottomSheet<MediaDevice>(
    context: context,
    builder: (sheet) {
      final p = sheet.palette;
      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(t('অডিও', 'Audio'), style: Theme.of(sheet).textTheme.titleLarge),
          ),
          for (final d in sorted)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: d.deviceId == active ? p.brandSoft : p.surface2, shape: BoxShape.circle),
                child: Icon(outputIcon(d.deviceId, speakerOn: d.deviceId == 'speaker'), size: 20, color: d.deviceId == active ? p.brand : p.muted),
              ),
              title: Text(label(d), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              trailing: d.deviceId == active ? Icon(LucideIcons.check, color: p.brand) : null,
              onTap: () => Navigator.pop(sheet, d),
            ),
          const SizedBox(height: 8),
        ]),
      );
    },
  );
  if (picked == null || !context.mounted) return;
  try {
    await select(picked);
  } catch (_) {
    if (context.mounted) showMessage(context, t('অডিও বদলানো যায়নি', 'Couldn’t switch audio'), error: true);
  }
}
