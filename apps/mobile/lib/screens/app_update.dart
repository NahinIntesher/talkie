import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../call/calls.dart';
import '../core/app_updates.dart';
import '../meet/meet_screen.dart';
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

/// Owns the root so a required update replaces every app route, including a floating chat.
class MandatoryUpdateGate extends StatelessWidget {
  const MandatoryUpdateGate({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final updates = context.watch<AppUpdates>();
    final onCall = context.select<Calls?, bool>(
      (calls) => calls?.phase != null && calls?.phase != CallPhase.ended,
    );
    final inMeeting = context.select<MeetingHub?, bool>(
      (meetings) => meetings?.current?.room != null,
    );
    final build = updates.required && !onCall && !inMeeting
        ? updates.available
        : null;
    if (build == null && !updates.initialCheckPending) return child;

    final prefs = context.watch<Prefs>();
    return MaterialApp(
      initialRoute: '/',
      title: 'Talkie',
      debugShowCheckedModeBanner: false,
      themeMode: prefs.theme,
      theme: ThemeData(colorSchemeSeed: Palette.light.brand2),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: Palette.dark.brand,
      ),
      locale: Locale(prefs.locale),
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemBars(Theme.of(context).brightness),
        child: child!,
      ),
      home: PopScope(
        canPop: false,
        child: build == null
            ? Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const LogoMark(size: 72),
                      const SizedBox(height: 24),
                      Text(
                        prefs.t(
                          'আপডেট যাচাই করা হচ্ছে…',
                          'Checking for updates…',
                        ),
                      ),
                      const SizedBox(height: 14),
                      const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ),
                ),
              )
            : _RequiredUpdateScreen(updates: updates, latestBuild: build),
      ),
    );
  }
}

class _RequiredUpdateScreen extends StatelessWidget {
  const _RequiredUpdateScreen({
    required this.updates,
    required this.latestBuild,
  });
  final AppUpdates updates;
  final int latestBuild;

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    final t = prefs.t;
    final p = context.palette;
    final type = Theme.of(context).textTheme;
    final buildLabel = digits('$latestBuild', prefs);
    final installedLabel = digits('${updates.installed}', prefs);
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -.82),
            radius: .95,
            colors: [p.brandSoft, p.bg],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, limits) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (limits.maxHeight - 40).clamp(
                    0.0,
                    double.infinity,
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Center(child: LogoMark(size: 80)),
                        const SizedBox(height: 12),
                        Text(
                          'Talkie',
                          textAlign: TextAlign.center,
                          style: type.titleMedium,
                        ),
                        const SizedBox(height: 24),
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(color: p.border),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .07),
                                blurRadius: 32,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  t('আপডেট প্রয়োজন', 'Update required'),
                                  style: type.headlineMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                t(
                                  'Talkie ব্যবহার করতে নতুন সংস্করণ ইনস্টল করুন।',
                                  'Install the latest version to continue using Talkie.',
                                ),
                                style: type.bodyMedium?.copyWith(
                                  color: p.muted,
                                ),
                              ),
                              const SizedBox(height: 20),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: p.surface2,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t(
                                        'নতুন বিল্ড $buildLabel',
                                        'New build $buildLabel',
                                      ),
                                      style: type.titleSmall,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      t(
                                        'ইনস্টল করা বিল্ড $installedLabel',
                                        'Installed build $installedLabel',
                                      ),
                                      style: type.bodySmall?.copyWith(
                                        color: p.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                              GradientButton(
                                label: t('আপডেট করুন', 'Update now'),
                                icon: LucideIcons.download,
                                onPressed: () => _openUpdate(context, updates),
                              ),
                              const SizedBox(height: 8),
                              Center(
                                child: TextButton(
                                  onPressed: updates.checking
                                      ? null
                                      : () async {
                                          final result = await updates.check(
                                            manual: true,
                                          );
                                          if (result ==
                                                  UpdateResult.unavailable &&
                                              context.mounted) {
                                            showMessage(
                                              context,
                                              t(
                                                'আপডেট যাচাই করা যায়নি। আবার চেষ্টা করুন।',
                                                'Couldn’t check for an update. Try again.',
                                              ),
                                              error: true,
                                            );
                                          }
                                        },
                                  child: Text(
                                    updates.checking
                                        ? t('যাচাই করা হচ্ছে…', 'Checking…')
                                        : t('আবার যাচাই করুন', 'Check again'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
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
      trailing: updates.checking
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(LucideIcons.chevronRight, size: 18, color: p.subtle),
      onTap: updates.checking
          ? null
          : () async {
              final result = await updates.check(manual: true);
              if (context.mounted &&
                  result == UpdateResult.available &&
                  !updates.required) {
                await _openUpdate(context, updates);
              } else if (context.mounted && result != UpdateResult.available) {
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
