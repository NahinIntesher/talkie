import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'dart:math' as math;

import '../core/config.dart';
import 'theme.dart';

class ForwardMessageIcon extends StatelessWidget {
  const ForwardMessageIcon({super.key, this.color, this.size});
  final Color? color;
  final double? size;

  @override
  Widget build(BuildContext context) =>
      Transform.flip(flipX: true, child: Icon(LucideIcons.replyAll, color: color, size: size));
}

class VoiceWaveform extends StatelessWidget {
  const VoiceWaveform({super.key, required this.samples, required this.color, required this.activeColor, this.progress = 0});
  final List<num> samples;
  final Color color, activeColor;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final bars = samples.isEmpty ? List<num>.filled(32, 12) : samples;
    final count = math.min(40, bars.length);
    return ExcludeSemantics(child: LayoutBuilder(builder: (_, bounds) => Row(children: [
      for (var i = 0; i < count; i++)
        Expanded(child: Center(child: Container(
          width: math.min(3.0, bounds.maxWidth / count * .58),
          height: bounds.maxHeight * (.14 + .75 * (bars[i * bars.length ~/ count] / 100).clamp(0.0, 1.0)),
          decoration: BoxDecoration(
            color: i < progress * count ? activeColor : color,
            borderRadius: BorderRadius.circular(8),
          ),
        ))),
    ])));
  }
}

class LiveVoiceWaveform extends StatefulWidget {
  const LiveVoiceWaveform({super.key, required this.samples, required this.sampleCount, required this.color});

  final List<double> samples;
  final ValueListenable<int> sampleCount;
  final Color color;

  @override
  State<LiveVoiceWaveform> createState() => _LiveVoiceWaveformState();
}

class _LiveVoiceWaveformState extends State<LiveVoiceWaveform> with SingleTickerProviderStateMixin {
  late final AnimationController _scroll = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 64), value: 1,
  );

  @override
  void initState() {
    super.initState();
    widget.sampleCount.addListener(_onSample);
  }

  @override
  void didUpdateWidget(LiveVoiceWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sampleCount != oldWidget.sampleCount) {
      oldWidget.sampleCount.removeListener(_onSample);
      widget.sampleCount.addListener(_onSample);
    }
  }

  void _onSample() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.value = 1;
    } else {
      _scroll.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: RepaintBoundary(child: CustomPaint(
    size: Size.infinite,
    painter: _LiveVoicePainter(widget.samples, widget.sampleCount, _scroll, widget.color),
  )));

  @override
  void dispose() {
    widget.sampleCount.removeListener(_onSample);
    _scroll.dispose();
    super.dispose();
  }
}

class _LiveVoicePainter extends CustomPainter {
  _LiveVoicePainter(this.samples, this.sampleCount, this.scroll, this.color)
      : super(repaint: Listenable.merge([sampleCount, scroll]));

  final List<double> samples;
  final ValueListenable<int> sampleCount;
  final Animation<double> scroll;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final count = (size.width / 4).floor().clamp(1, 40);
    final pitch = size.width / count;
    final width = math.min(3.0, pitch * .58);
    final ink = Paint();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = 0; i <= count; i++) {
      final source = samples.length - 1 - i;
      final level = source >= 0 ? samples[source] / 100 : 0.0;
      final height = math.max(2.0, size.height * (.1 + .82 * level));
      final x = size.width - (i - .5 + scroll.value) * pitch;
      ink.color = source >= 0 ? color : color.withValues(alpha: .26);
      canvas.drawRRect(RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, size.height / 2), width: width, height: height),
        const Radius.circular(2),
      ), ink);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LiveVoicePainter oldDelegate) =>
      color != oldDelegate.color || samples != oldDelegate.samples || sampleCount != oldDelegate.sampleCount;
}

/// The Talkie app icon (assets/brand/talkie-icon.png, made from assets/brand/talkie in the repository).
class LogoMark extends StatelessWidget {
  const LogoMark({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/brand/talkie-icon.png',
        width: size,
        height: size,
        filterQuality: FilterQuality.high,
        semanticLabel: 'Talkie',
      );
}

const _tones = [
  [Color(0xFF6366F1), Color(0xFF8B5CF6)],
  [Color(0xFFD946EF), Color(0xFFEC4899)],
  [Color(0xFF0EA5E9), Color(0xFF6366F1)],
  [Color(0xFF10B981), Color(0xFF14B8A6)],
  [Color(0xFFF59E0B), Color(0xFFF97316)],
  [Color(0xFFF43F5E), Color(0xFFEF4444)],
];

/// A page title for app bars. Bangla glyphs sit high on the line, so they get a small nudge down
/// to line up with the round buttons beside them.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});
  final String text;
  static final _bangla = RegExp(r'[\u0980-\u09FF]');
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: _bangla.hasMatch(text) ? 5 : 0),
        child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: _bangla.hasMatch(text) ? 0 : -0.8)),
      );
}

/// A small section label (RECENT, VIEWED…).
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
        child: Text(text, style: TextStyle(fontSize: 12.5, letterSpacing: 0, fontWeight: FontWeight.w600, color: context.palette.subtle)),
      );
}

/// A round, softly filled icon button for app bars (camera, menu, …).
class BarButton extends StatelessWidget {
  const BarButton({super.key, required this.icon, required this.tooltip, this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: p.surface2,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox.square(dimension: 40, child: Icon(icon, size: 20, color: p.text)),
          ),
        ),
      ),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.url, this.size = 44, this.group = false});
  final String name;
  final String? url;
  final double size;
  final bool group;
  @override
  Widget build(BuildContext context) {
    if (url != null) {
      return ClipOval(child: CachedNetworkImage(imageUrl: Config.asset(url!), width: size, height: size, fit: BoxFit.cover, errorWidget: (_, _, _) => _initials()));
    }
    return _initials();
  }

  Widget _initials() {
    final tone = _tones[name.runes.fold<int>(0, (a, b) => a + b) % _tones.length];
    final initials = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).take(2).map((p) => String.fromCharCode(p.runes.first).toUpperCase()).join();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: tone, begin: Alignment.topLeft, end: Alignment.bottomRight)),
      alignment: Alignment.center,
      child: group ? Icon(Icons.groups_rounded, color: Colors.white, size: size * 0.5) : Text(initials.isEmpty ? '?' : initials, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.38)),
    );
  }
}

/// Status and navigation bars drawn over the app (edge-to-edge): see-through, with icons that suit the theme.
/// With Android's three-button navigation the system adds a soft scrim behind the buttons so they stay visible.
SystemUiOverlayStyle systemBars(Brightness brightness, {bool darkScreen = false}) {
  final dark = darkScreen || brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    systemNavigationBarContrastEnforced: true,
  );
}

/// Space a bottom sheet or the end of a list must keep free: the keyboard, or else the system navigation bar.
double bottomClearance(BuildContext context) =>
    math.max(MediaQuery.viewInsetsOf(context).bottom, MediaQuery.paddingOf(context).bottom);

/// The main call-to-action button with the brand gradient.
class GradientButton extends StatelessWidget {
  const GradientButton({super.key, required this.label, this.onPressed, this.loading = false, this.icon});
  static const radius = BorderRadius.all(Radius.circular(18));
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null && !loading;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: enabled ? 1 : 0.55,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: p.gradient, borderRadius: radius, boxShadow: [if (enabled) BoxShadow(color: p.brand.withValues(alpha: 0.16), blurRadius: 14, offset: const Offset(0, 5))]),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            onTap: enabled
                ? () {
                    HapticFeedback.lightImpact();
                    onPressed!();
                  }
                : null,
            child: SizedBox(
              height: 54,
              child: Center(
                child: loading
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Palette.onBrand))
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                          style: const TextStyle(color: Palette.onBrand, fontWeight: FontWeight.w800, fontSize: 16))),
                        if (icon != null) ...[const SizedBox(width: 8), Icon(icon, color: Palette.onBrand, size: 20)],
                      ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void showMessage(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? context.palette.danger : null));
}

/// A profile photo full screen, zoomable, as WhatsApp opens it from a profile.
Future<void> showProfilePhoto(BuildContext context, {required String name, required String url}) =>
    Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => _ProfilePhoto(name: name, url: url),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ));

class _ProfilePhoto extends StatelessWidget {
  const _ProfilePhoto({required this.name, required this.url});
  final String name;
  final String url;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemBars(Brightness.dark, darkScreen: true),
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
          body: Center(
            child: InteractiveViewer(
              maxScale: 5,
              child: CachedNetworkImage(
                imageUrl: Config.asset(url),
                fit: BoxFit.contain,
                width: double.infinity,
                placeholder: (_, _) => const SizedBox(width: 32, height: 32, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5)),
                errorWidget: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
              ),
            ),
          ),
        ),
      );
}
