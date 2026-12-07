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
    final buildLabel = digits(updates.latestName ?? '$latestBuild', prefs);
    final installedLabel = digits(updates.installedName ?? '${updates.installed}', prefs);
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
                        const Center(child: _AndroidBadge(size: 84)),
                        const SizedBox(height: 22),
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
                              const SizedBox(height: 18),
                              Row(children: [
                                Expanded(child: _BuildBox(label: t('ইনস্টল করা', 'Installed'), value: installedLabel)),
                                const SizedBox(width: 10),
                                Expanded(child: _BuildBox(label: t('সর্বশেষ', 'Latest'), value: buildLabel, highlight: true)),
                              ]),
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
          color: const Color(0xFF3DDC84).withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.android, size: 20, color: Color(0xFF1F9D58)),
      ),
      title: Text(
        latest == null
            ? t('অ্যাপ আপডেট', 'App update')
            : t('নতুন আপডেট আছে', 'Update available'),
        style: TextStyle(fontWeight: FontWeight.w700, color: p.text),
      ),
      subtitle: updates.installedName == null
          ? null
          : Text(
              latest != null && updates.latestName != null
                  ? '${t('সংস্করণ', 'Version')} ${digits(updates.installedName!, prefs)} → ${digits(updates.latestName!, prefs)}'
                  : '${t('সংস্করণ', 'Version')} ${digits(updates.installedName!, prefs)}',
              style: TextStyle(color: p.muted, fontSize: 12.5),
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
                          'You’re on the latest version.',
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

/// The Android robot on a soft green tile, for the update screen.
class _AndroidBadge extends StatelessWidget {
  const _AndroidBadge({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF3DDC84).withValues(alpha: dark ? 0.16 : 0.18),
        borderRadius: BorderRadius.circular(size * 0.3),
        border: Border.all(color: const Color(0xFF3DDC84).withValues(alpha: 0.35)),
      ),
      child: Icon(Icons.android, size: size * 0.56, color: dark ? const Color(0xFF3DDC84) : const Color(0xFF1F9D58)),
    );
  }
}

/// One build number (installed or latest) in a small card.
class _BuildBox extends StatelessWidget {
  const _BuildBox({required this.label, required this.value, this.highlight = false});
  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: highlight ? p.brandSoft : p.surface2, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: p.muted, fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(color: highlight ? p.brand : p.text, fontSize: 20, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}
