import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_updates.dart';
import '../core/prefs.dart';
import '../ui/format.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

Future<void> _openUpdate(BuildContext context, AppUpdates updates) async {
  final prefs = context.read<Prefs>();
  try {
    if (await launchUrl(
      updates.updatePage(prefs.locale),
      mode: LaunchMode.externalApplication,
    )) {
      return;
    }
  } catch (_) {}
  if (context.mounted) {
    showMessage(
      context,
      prefs.t('আপডেট পেজ খোলা যায়নি।', 'Couldn’t open the update page.'),
      error: true,
    );
  }
}

class AppUpdateBanner extends StatelessWidget {
  const AppUpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = context.watch<AppUpdates?>();
    final build = updates?.available;
    if (updates == null || !updates.showBanner || build == null) {
      return const SizedBox.shrink();
    }
    final prefs = context.watch<Prefs>();
    final p = context.palette;
    final t = prefs.t;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.brandSoft,
          border: Border.all(color: p.brand.withValues(alpha: .25)),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.download, size: 20, color: p.brand),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t('নতুন আপডেট আছে', 'Update available'),
                      style: TextStyle(
                        color: p.text,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: t('পরে দেখুন', 'Remind me later'),
                    onPressed: updates.dismissBanner,
                    icon: Icon(LucideIcons.x, size: 18, color: p.muted),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 30, right: 6),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      t('বিল্ড ${digits('$build', prefs)}', 'Build $build'),
                      style: TextStyle(color: p.muted),
                    ),
                    TextButton(
                      onPressed: () => _openUpdate(context, updates),
                      child: Text(t('আপডেট', 'Update')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AppUpdateSettingsRow extends StatelessWidget {
  const AppUpdateSettingsRow({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = context.watch<AppUpdates?>();
    if (updates == null || !updates.supported) return const SizedBox.shrink();
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final build = updates.installed;
    final latest = updates.available;
    final p = context.palette;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: p.brandSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(LucideIcons.download, size: 18, color: p.brand),
      ),
      title: Text(
        latest == null
            ? t('অ্যাপ আপডেট', 'App update')
            : t('নতুন আপডেট আছে', 'Update available'),
        style: TextStyle(fontWeight: FontWeight.w700, color: p.text),
      ),
      subtitle: build == null
          ? null
          : Text(
              t(
                'ইনস্টল করা বিল্ড ${digits('$build', prefs)}',
                'Installed build $build',
              ),
            ),
      trailing: updates.checking
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(LucideIcons.chevronRight, size: 18, color: p.subtle),
      onTap: updates.checking
          ? null
          : () async {
              if (latest != null) return _openUpdate(context, updates);
              final result = await updates.check(manual: true);
              if (!context.mounted) return;
              if (result == UpdateResult.available) {
                await _openUpdate(context, updates);
              } else {
                showMessage(
                  context,
                  result == UpdateResult.current
                      ? t(
                          'সর্বশেষ সংস্করণ ইনস্টল করা আছে।',
                          'You’re on the latest build.',
                        )
                      : t(
                          'আপডেট যাচাই করা যায়নি। আবার চেষ্টা করুন।',
                          'Couldn’t check for updates. Try again.',
                        ),
                  error: result == UpdateResult.unavailable,
                );
              }
            },
    );
  }
}
