import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../core/prefs.dart';
import '../ui/theme.dart';

enum MeetLeaveChoice { leave, end }

Future<MeetLeaveChoice?> showMeetLeaveSheet(BuildContext context) {
  final t = context.read<Prefs>().t;
  final palette = context.palette;
  final danger = Theme.of(context).brightness == Brightness.dark
      ? palette.danger
      : const Color(0xffa51f38);
  var confirmingEnd = false;
  return showModalBottomSheet<MeetLeaveChoice>(
    context: context,
    backgroundColor: palette.surface,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (_, update) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text(
                confirmingEnd ? t('সবার জন্য মিটিং শেষ করবেন?', 'End meeting for everyone?') : t('মিটিং ছেড়ে যাবেন?', 'Leave meeting?'),
                style: Theme.of(sheet).textTheme.titleLarge?.copyWith(color: palette.text),
              )),
              IconButton(
                tooltip: t('বন্ধ করুন', 'Close'),
                color: palette.text,
                onPressed: () => Navigator.pop(sheet),
                icon: const Icon(LucideIcons.x),
              ),
            ]),
            if (!confirmingEnd)
              Text(t(
                'সবার জন্য মিটিং শেষ করতে না চাইলে শুধু কল ছেড়ে যেতে পারেন।',
                "You can just leave the call if you don't want to end it for everyone else",
              ), style: TextStyle(color: palette.muted)),
            const SizedBox(height: 14),
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              tileColor: palette.surface2,
              textColor: palette.text,
              iconColor: palette.text,
              leading: Icon(confirmingEnd ? LucideIcons.arrowLeft : LucideIcons.logOut),
              title: Text(confirmingEnd ? t('ফিরে যান', 'Go back') : t('শুধু মিটিং ছেড়ে যান', 'Just leave the meeting')),
              onTap: confirmingEnd ? () => update(() => confirmingEnd = false) : () => Navigator.pop(sheet, MeetLeaveChoice.leave),
            ),
            const SizedBox(height: 8),
            ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              tileColor: Color.alphaBlend(palette.danger.withValues(alpha: .12), palette.surface),
              textColor: danger,
              iconColor: danger,
              leading: const Icon(LucideIcons.phoneOff),
              title: Text(t('সবার জন্য মিটিং শেষ করুন', 'End meeting for everyone')),
              onTap: confirmingEnd ? () => Navigator.pop(sheet, MeetLeaveChoice.end) : () => update(() => confirmingEnd = true),
            ),
          ]),
        ),
      ),
    ),
  );
}
