import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talkie/ui/chat_theme.dart';

double contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

void main() {
  test('message text, metadata, receipts and inset text stay readable', () {
    for (final preset in ChatThemePreset.values) {
      for (final mode in Brightness.values) {
        final colors = preset.colors(mode);
        final inset = Color.alphaBlend(
          colors.ink.withValues(alpha: .06),
          colors.bubble,
        );
        final label = '${preset.name}/${mode.name}';
        expect(
          contrast(colors.ink, colors.bubble),
          greaterThanOrEqualTo(4.5),
          reason: '$label message',
        );
        expect(
          contrast(colors.meta, colors.bubble),
          greaterThanOrEqualTo(4.5),
          reason: '$label metadata',
        );
        expect(
          contrast(colors.receipt, colors.bubble),
          greaterThanOrEqualTo(4.5),
          reason: '$label receipt',
        );
        expect(
          contrast(colors.ink, inset),
          greaterThanOrEqualTo(4.5),
          reason: '$label quoted text or document',
        );
      }
    }
  });

  test('Talkie Gold retains its light palette and strengthens dark message contrast', () {
    final light = ChatThemePreset.resolve(null).colors(Brightness.light);
    final dark = ChatThemePreset.resolve(null).colors(Brightness.dark);

    expect(light.bubble, const Color(0xffffcd57));
    expect(dark.bubble, const Color(0xff735015));
    expect(dark.ink, Colors.white);
    expect(contrast(dark.ink, dark.bubble), greaterThanOrEqualTo(7));
    expect(light.doodle, 'gold-light');
    expect(dark.doodle, 'gold-dark');
  });
}
