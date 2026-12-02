import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:permission_handler/permission_handler.dart';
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

const _audio = MethodChannel('talkie/audio');

/// One place call audio can play. [kind] is earpiece, speaker, wired or bluetooth.
class AudioRoute {
  const AudioRoute(this.id, this.kind, this.name, {this.active = false, this.native = false});
  final String id;
  final String kind;
  final String name;
  final bool active;
  final bool native;
}

/// Every output the call can use right now. Android 12+ asks the system directly (this sees USB-C
/// earphones and Bluetooth earbuds); older phones use WebRTC's list.
Future<List<AudioRoute>> audioRoutes() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      final rows = await _audio.invokeListMethod<Map<Object?, Object?>>('routes');
      if (rows != null && rows.isNotEmpty) {
        return [
          for (final r in rows)
            AudioRoute('${r['id']}', '${r['kind']}', '${r['name'] ?? ''}', active: r['active'] == true, native: true),
        ];
      }
    } catch (_) {}
  }
  final outputs = await Hardware.instance.audioOutputs();
  return [
    for (final d in outputs)
      AudioRoute(d.deviceId, d.deviceId == 'wired-headset' ? 'wired' : d.deviceId, d.label == d.deviceId ? '' : d.label),
  ];
}

/// Moves the call's sound to [route].
Future<void> useAudioRoute(AudioRoute route) async {
  if (route.native) {
    final done = await _audio.invokeMethod<bool>('select', {'id': route.id});
    if (done != true) throw StateError('Audio route not available');
    return;
  }
  if (route.kind == 'speaker' || route.kind == 'earpiece') {
    try {
      await AudioManager.instance.setSpeakerOutputPreferred(route.kind == 'speaker');
    } catch (_) {}
  }
  await Hardware.instance.selectAudioOutput(MediaDevice(route.id, route.name, 'audiooutput', route.id));
}

/// The phone's own loudspeaker or earpiece.
Future<void> usePhoneAudio(bool speaker) async {
  try {
    final routes = await audioRoutes();
    final target = routes.where((r) => r.native && r.kind == (speaker ? 'speaker' : 'earpiece')).firstOrNull;
    if (target != null) return await useAudioRoute(target);
  } catch (_) {}
  try {
    await AudioManager.instance.setSpeakerOutputPreferred(speaker);
  } catch (_) {}
}

/// Lets Android show Bluetooth headsets and earbuds to the call (Android 12+ asks for "Nearby devices").
Future<void> askBluetoothAccess() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    if (!await Permission.bluetoothConnect.isGranted) await Permission.bluetoothConnect.request();
  } catch (_) {}
}

/// WhatsApp-style audio button: with only the phone it switches speaker ⇄ earpiece; with headphones or
/// Bluetooth connected it lists every output and plays through the one picked.
Future<void> chooseAudioOutput(
  BuildContext context, {
  required String? current,
  required bool speakerOn,
  required Future<void> Function() toggleSpeaker,
  required Future<void> Function(AudioRoute route) select,
}) async {
  final List<AudioRoute> outputs;
  try {
    outputs = await audioRoutes();
  } catch (_) {
    await toggleSpeaker();
    return;
  }
  if (!context.mounted) return;
  if (!outputs.any((d) => isExternalOutput(d.kind))) {
    await toggleSpeaker();
    return;
  }
  final t = context.read<Prefs>().t;
  final fallback = current ?? (speakerOn ? 'speaker' : 'earpiece');
  final anyActive = outputs.any((d) => d.active);
  bool inUseOf(AudioRoute d) => anyActive ? d.active : d.kind == fallback;
  String label(AudioRoute d) => switch (d.kind) {
        'speaker' => t('স্পিকার', 'Speaker'),
        'earpiece' => t('ফোন', 'Phone'),
        'wired' => d.name.isNotEmpty ? d.name : t('হেডফোন', 'Headphones'),
        _ => d.name.isNotEmpty ? d.name : 'Bluetooth',
      };
  final connected = outputs.where((d) => isExternalOutput(d.kind)).toList()
    ..sort((a, b) => (a.kind == 'bluetooth' ? 0 : 1).compareTo(b.kind == 'bluetooth' ? 0 : 1));
  final phone = outputs.where((d) => !isExternalOutput(d.kind)).toList()
    ..sort((a, b) => (a.kind == 'earpiece' ? 0 : 1).compareTo(b.kind == 'earpiece' ? 0 : 1));
  final picked = await showModalBottomSheet<AudioRoute>(
    context: context,
    builder: (sheet) {
      final p = sheet.palette;
      Widget group(String text) => Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 24, 6),
            child: Text(text.toUpperCase(), style: TextStyle(fontSize: 11, letterSpacing: 0.9, fontWeight: FontWeight.w800, color: p.subtle)),
          );
      Widget option(AudioRoute d) {
        final inUse = inUseOf(d);
        final kind = switch (d.kind) {
          'earpiece' => t('ফোনের কানে', 'Earpiece'),
          'speaker' => t('লাউডস্পিকার', 'Loudspeaker'),
          'wired' => t('তারওয়ালা / USB', 'Wired / USB'),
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
                    child: Icon(outputIcon(d.kind, speakerOn: d.kind == 'speaker'), size: 20, color: inUse ? p.brand : p.muted),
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
