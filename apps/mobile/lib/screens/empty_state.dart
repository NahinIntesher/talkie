import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../ui/theme.dart';

/// Which little animation an empty screen shows.
enum EmptyKind { search, chat, people, media, calls, meet, link, bell }

/// What a screen shows when there is nothing in it: a soft looping animation, a short title,
/// and optionally one line under it and one action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.kind, required this.title, this.subtitle, this.action, this.compact = false});
  final EmptyKind kind;
  final String title;
  final String? subtitle;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduce = MediaQuery.of(context).disableAnimations;
    // Sized from the screen, not the parent: this also sits in slivers that ask for intrinsic sizes.
    final size = (MediaQuery.sizeOf(context).height * (compact ? 0.15 : 0.2)).clamp(84.0, compact ? 124.0 : 172.0);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox.square(
            dimension: size,
            child: Lottie.asset('assets/lottie/${kind.name}.json', animate: !reduce, repeat: true, frameRate: FrameRate.max,
              errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ),
          const SizedBox(height: 8),
          Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: compact ? 15 : 17, fontWeight: FontWeight.w800, color: p.text)),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, textAlign: TextAlign.center, style: TextStyle(color: p.muted, height: 1.35, fontWeight: FontWeight.w500)),
          ],
          if (action != null) ...[const SizedBox(height: 18), action!],
        ]),
      ),
    );
  }
}
