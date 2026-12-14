import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The same palette as the web app (apps/web/app/globals.css). Brand colour: Talkie gold.
/// [brand] is the text/icon shade (deep gold on light, bright gold on dark); [gradient] is the bright gold fill,
/// which always carries [onBrand] (dark) text. Own message bubbles use [bubbleOut] with [bubbleOutText].
class Palette {
  const Palette({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.border,
    required this.text,
    required this.muted,
    required this.subtle,
    required this.brand,
    required this.brand2,
    required this.accent,
    required this.brandSoft,
    required this.success,
    required this.danger,
    required this.bubbleOut,
    required this.bubbleOutText,
    required this.wallpaper,
  });

  final Color bg, surface, surface2, surface3, border, text, muted, subtle, brand, brand2, accent, brandSoft, success, danger, bubbleOut, bubbleOutText, wallpaper;

  /// Text and icons on the gold gradient fills.
  static const onBrand = Color(0xFF1F1300);
  static const fill = [Color(0xFFFFCF58), Color(0xFFFFC437), Color(0xFFFFB51D)];

  static const light = Palette(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF5F5F6),
    surface3: Color(0xFFEDEDEF),
    border: Color(0xFFEAEAEC),
    text: Color(0xFF191B20),
    muted: Color(0xFF60626C),
    subtle: Color(0xFF676973),
    brand: Color(0xFF945100),
    brand2: Color(0xFFD97706),
    accent: Color(0xFFEA580C),
    brandSoft: Color(0xFFFFF2CF),
    success: Color(0xFF12A150),
    danger: Color(0xFFDC2645),
    bubbleOut: Color(0xFFFFBC00),
    bubbleOutText: Color(0xFF1C1200),
    wallpaper: Color(0xFFF6EFE6),
  );

  /// Neutral charcoal backgrounds shared with the web app.
  static const dark = Palette(
    bg: Color(0xFF181A1D),
    surface: Color(0xFF1C1E21),
    surface2: Color(0xFF282B2F),
    surface3: Color(0xFF33363B),
    border: Color(0xFF34373B),
    text: Color(0xFFF6F6F7),
    muted: Color(0xFFB6BBC5),
    subtle: Color(0xFFABB0BA),
    brand: Color(0xFFFBBF24),
    brand2: Color(0xFFFFC437),
    accent: Color(0xFFFB923C),
    brandSoft: Color(0xFF493918),
    success: Color(0xFF3FD08A),
    danger: Color(0xFFFF6F86),
    bubbleOut: Color(0xFF956C13),
    bubbleOutText: Color(0xFFFFFFFF),
    wallpaper: Color(0xFF0C1114),
  );

  LinearGradient get gradient => const LinearGradient(colors: fill, stops: [0, 0.55, 1.1], begin: Alignment.topLeft, end: Alignment.bottomRight);
}

extension PaletteOf on BuildContext {
  Palette get palette => Theme.of(this).brightness == Brightness.dark ? Palette.dark : Palette.light;
}

ThemeData buildTheme(Brightness brightness, {required bool bangla, String? font}) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final base = ThemeData(brightness: brightness, useMaterial3: true, fontFamily: font);
  final text = base.textTheme.apply(bodyColor: p.text, displayColor: p.text);
  return base.copyWith(
    scaffoldBackgroundColor: p.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: p.brand, brightness: brightness).copyWith(
      primary: p.brand,
      surface: p.surface,
      onSurface: p.text,
      onSurfaceVariant: p.muted,
      surfaceContainerLow: p.bg,
      surfaceContainer: p.surface2,
      surfaceContainerHigh: p.surface3,
      error: p.danger,
    ),
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: bangla ? 0 : -0.5),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: bangla ? 0 : -0.3),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0),
      bodyLarge: text.bodyLarge?.copyWith(letterSpacing: 0),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w400, letterSpacing: 0),
      bodySmall: text.bodySmall?.copyWith(letterSpacing: 0),
    ),
    appBarTheme: AppBarTheme(systemOverlayStyle: _bars(brightness), backgroundColor: p.bg, toolbarHeight: 64, foregroundColor: p.text, elevation: 0, scrolledUnderElevation: 0, centerTitle: false, titleTextStyle: text.titleLarge?.copyWith(fontSize: 21, fontWeight: FontWeight.w600, letterSpacing: bangla ? 0 : -0.4, height: 1.25, leadingDistribution: TextLeadingDistribution.even)),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      backgroundColor: Palette.fill[1],
      foregroundColor: Palette.onBrand,
      minimumSize: const Size(64, 46),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    )),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      foregroundColor: p.text,
      side: BorderSide(color: p.border),
      minimumSize: const Size(64, 46),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    )),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(elevation: 3, highlightElevation: 5),
    dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface2,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      // A focused field: one thin gold line, no heavy outline (same as the web app).
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.brand.withValues(alpha: 0.6), width: 1)),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.danger, width: 1.5)),
      hintStyle: TextStyle(color: p.subtle, fontWeight: FontWeight.w400),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: p.text, contentTextStyle: TextStyle(color: p.bg, fontWeight: FontWeight.w600), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: p.surface, surfaceTintColor: Colors.transparent, showDragHandle: true, dragHandleColor: p.surface3, dragHandleSize: const Size(40, 4), shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
    dialogTheme: DialogThemeData(backgroundColor: p.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26))),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: PredictiveBackPageTransitionsBuilder()}),
  );
}

SystemUiOverlayStyle _bars(Brightness brightness) {
  final dark = brightness == Brightness.dark;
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
