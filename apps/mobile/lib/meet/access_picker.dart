import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/prefs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// The three ways into a meeting, as cards. The host picks one when creating and can change it any time.
class AccessPicker extends StatelessWidget {
  const AccessPicker({super.key, required this.value, required this.onChanged, this.label = true, this.compact = false});
  final bool label;
  final bool compact;
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Prefs>().t;
    final p = context.palette;
    final options = [
      ('open', LucideIcons.globe, t('লিংক থাকলেই যে কেউ', 'Anyone with the link'), t('কাউকে অপেক্ষা করতে হবে না', 'No one waits to be let in')),
      ('trusted', LucideIcons.doorOpen, t('শুধু আমন্ত্রিতরা', 'Only invited people'), t('লিংক পাওয়া অন্যরা অনুমতি চাইবে', 'Others with the link ask to join')),
      ('restricted', LucideIcons.shieldCheck, t('শুধু আমন্ত্রিতরা, আর কেউ না', 'Only invited people, no one else'), t('অন্যরা অনুমতিও চাইতে পারবে না', 'Others can’t even ask')),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (label) Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(t('কে অনুমতি ছাড়া ঢুকতে পারবে', 'Who can join without asking'), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.muted)),
      ),
      for (final (key, icon, label, note) in options)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: value == key ? p.brandSoft : p.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: value == key ? p.brand : p.border)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onChanged == null ? null : () => onChanged!(key),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: value == key ? p.brand : p.surface2, borderRadius: BorderRadius.circular(12)),
                    child: Icon(icon, size: 20, color: value == key ? Colors.white : p.muted),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(compact ? switch (key) {
                        'trusted' => t('আমন্ত্রিতরা ও যোগদানের অনুরোধ', 'Invited people with join requests'),
                        'restricted' => t('শুধু আমন্ত্রণে', 'Invitation only'),
                        _ => label,
                      } : label, style: TextStyle(fontWeight: FontWeight.w600, color: p.text)),
                      if (!compact) Text(note, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.subtle)),
                    ]),
                  ),
                  if (value == key) Icon(LucideIcons.check, size: 20, color: p.brand),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// Saves a new way in right away; opening the meeting to anyone also lets in whoever is already waiting.
Future<void> saveAccess(String code, String access, {required bool live}) async {
  await api.patch('/meet/meetings/$code', {'access': access});
  if (access == 'open' && live) {
    try {
      await api.post('/meet/meetings/$code/admit-all');
    } catch (_) {}
  }
}

/// "Who can join" as a sheet the host can open any time. Returns the access in effect when it closes.
Future<String> showAccessSheet(BuildContext context, {required String code, required String access, required bool live}) async {
  var current = access;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setSheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.read<Prefs>().t('কে ঢুকতে পারবে', 'Who can join'), style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 14),
            AccessPicker(
              label: false,
              value: current,
              onChanged: (value) async {
                try {
                  await saveAccess(code, value, live: live);
                  setSheet(() => current = value);
                } catch (error) {
                  if (sheet.mounted) showMessage(sheet, '$error', error: true);
                }
              },
            ),
          ]),
        ),
      ),
    ),
  );
  return current;
}
