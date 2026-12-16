import 'package:flutter/material.dart';

import '../data/session.dart';

/// Ilova ranglari. To'q sariq faqat bitta ma'noda ishlatiladi: sessiya sizni kutyapti.
class Palette {
  const Palette._({
    required this.canvas,
    required this.panel,
    required this.hover,
    required this.ink,
    required this.muted,
    required this.line,
    required this.accent,
    required this.accentSoft,
    required this.waiting,
    required this.waitingSoft,
    required this.onStrong,
    required this.mark,
  });

  final Color canvas, panel, hover, ink, muted, line, accent, accentSoft, waiting, waitingSoft, onStrong, mark;

  static const light = Palette._(
    canvas: Color(0xFFEDF2F1),
    panel: Color(0xFFFFFFFF),
    hover: Color(0xFFE2EAE9),
    ink: Color(0xFF14211F),
    muted: Color(0xFF566664),
    line: Color(0xFFDCE4E3),
    accent: Color(0xFF0B6E69),
    accentSoft: Color(0xFFDDF0EE),
    waiting: Color(0xFFB8430B),
    waitingSoft: Color(0xFFFFEFE4),
    onStrong: Color(0xFFFFFFFF),
    mark: Color(0xFFFFE08A),
  );

  static const dark = Palette._(
    canvas: Color(0xFF0F1514),
    panel: Color(0xFF19211F),
    hover: Color(0xFF1F2927),
    ink: Color(0xFFE5ECEB),
    muted: Color(0xFF96A6A3),
    line: Color(0xFF2B3634),
    accent: Color(0xFF63D2C7),
    accentSoft: Color(0xFF17332F),
    waiting: Color(0xFFFFA263),
    waitingSoft: Color(0xFF35231A),
    onStrong: Color(0xFF0F1514),
    mark: Color(0xFF665012),
  );

  static Palette of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? dark : light;

  Color forState(SessionState s) => switch (s) {
    SessionState.waiting => waiting,
    SessionState.busy => accent,
    SessionState.answered => ink,
    SessionState.unfinished || SessionState.done => muted,
  };
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
  final base = ThemeData(
    brightness: brightness,
    fontFamily: 'Segoe UI',
    scaffoldBackgroundColor: p.canvas,
    colorScheme: ColorScheme.fromSeed(
      seedColor: p.accent,
      brightness: brightness,
      primary: p.accent,
      onPrimary: p.onStrong,
      surface: p.panel,
      onSurface: p.ink,
      outline: p.line,
    ),
    splashFactory: NoSplash.splashFactory,
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
    textSelectionTheme: TextSelectionThemeData(selectionColor: p.accent.withValues(alpha: .28)),
  );
  const padding = EdgeInsets.symmetric(horizontal: 18, vertical: 14);
  const label = TextStyle(fontFamily: 'Segoe UI', fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: 0);
  final text = base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink);
  return base.copyWith(
    // Material'ning harf oralig'i Roboto uchun, Segoe UI'ga keng keladi
    textTheme: text.copyWith(
      bodyLarge: text.bodyLarge?.copyWith(letterSpacing: 0),
      bodyMedium: text.bodyMedium?.copyWith(letterSpacing: 0),
      labelLarge: text.labelLarge?.copyWith(letterSpacing: 0),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(padding: padding, shape: shape, textStyle: label),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        padding: padding,
        shape: shape,
        textStyle: label,
        foregroundColor: p.ink,
        side: BorderSide(color: p.line),
      ),
    ),
  );
}
