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
  final connected = outputs.where((d) => isExternalOutput(d.deviceId)).toList();
  final phone = outputs.where((d) => !isExternalOutput(d.deviceId)).toList()
    ..sort((a, b) => (a.deviceId == 'earpiece' ? 0 : 1).compareTo(b.deviceId == 'earpiece' ? 0 : 1));
  final picked = await showModalBottomSheet<MediaDevice>(
    context: context,
    builder: (sheet) {
      final p = sheet.palette;
      Widget group(String text) => Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 24, 6),
            child: Text(text.toUpperCase(), style: TextStyle(fontSize: 11, letterSpacing: 0.9, fontWeight: FontWeight.w800, color: p.subtle)),
          );
      Widget option(MediaDevice d) {
        final inUse = d.deviceId == active;
        final kind = switch (d.deviceId) {
          'earpiece' => t('ফোনের কানে', 'Earpiece'),
          'speaker' => t('লাউডস্পিকার', 'Loudspeaker'),
          'wired-headset' => t('তারওয়ালা', 'Wired'),
          _ => 'Bluetooth',
        };
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Material(
            color: inUse ? p.brandSoft : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: inUse ? p.brand.withValues(alpha: 0.45) : Colors.transparent, width: 1.5),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => Navigator.pop(sheet, d),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: inUse ? p.brand.withValues(alpha: 0.18) : p.surface2, shape: BoxShape.circle),
                    child: Icon(outputIcon(d.deviceId, speakerOn: d.deviceId == 'speaker'), size: 20, color: inUse ? p.brand : p.muted),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(label(d), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 2),
                      Text(kind, style: TextStyle(color: p.subtle, fontWeight: FontWeight.w600, fontSize: 12.5)),
                    ]),
                  ),
                  if (inUse)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(gradient: p.gradient, borderRadius: BorderRadius.circular(99)),
                      child: Text(t('চলছে', 'In use'), style: const TextStyle(color: Palette.onBrand, fontWeight: FontWeight.w800, fontSize: 11.5)),
                    ),
                ]),
              ),
            ),
          ),
        );
      }

      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 24, 4),
            child: Text(t('অডিও', 'Audio'), style: Theme.of(sheet).textTheme.titleLarge),
          ),
          if (connected.isNotEmpty) ...[group(t('কানেক্টেড', 'Connected')), for (final d in connected) option(d)],
          if (phone.isNotEmpty) ...[group(t('এই ফোন', 'This phone')), for (final d in phone) option(d)],
          const SizedBox(height: 12),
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
