import 'package:flutter/material.dart';

import 'app_color_theme.dart';
import 'phone_app_theme.dart';

/// Cook shell + home tokens. Reads the phone color theme roles.
abstract final class CookTheme {
  static AppColorTheme get _c => PhoneAppTheme.instance.colors;
  static bool get _dark => !_c.light;

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  // --- Surfaces ---
  static Color get bgTop => _c.bg;
  static Color get bgBot => _mix(_c.bg, _c.surface, 0.65);
  static Color get card => _c.surface;
  static Color get separator => _mix(_c.surface, _c.text, _dark ? 0.16 : 0.14);
  static Color get elevatedFill => _c.surface;
  static Color get tertiaryFill => _mix(_c.surface, _c.bg, 0.35);

  // --- Text ---
  static Color get fg => _c.text;
  static Color get muted => _mix(_c.text, _c.bg, _dark ? 0.42 : 0.38);
  static Color get secondaryLabel => _mix(_c.text, _c.bg, 0.22);

  // --- Primary: dial, active tab, buttons ---
  static Color get neon => _c.primary;
  static Color get neonFill => _c.primary;
  static Color get tint => _c.primary;
  static Color get tintSoft => _c.primary.withValues(alpha: _dark ? 0.22 : 0.16);
  static Color get neonDim => tintSoft;
  static Color get controlAccent => tint;

  static Color get arcTrack => _mix(_c.bg, _c.primary, _dark ? 0.28 : 0.18);
  static Color get gaugeTrack => arcTrack;
  static Color get setArcColor => tint;

  static const Color white = Color(0xFFFFFFFF);

  /// Firepot reading. Same in every theme.
  static const Color firepot = Color(0xFFFF5F3C);

  /// Live chamber temp and the active Wi-Fi mark.
  static Color get chamberYellow => _c.live;

  /// Alarm. Same in every theme.
  static const Color error = Color(0xFFF472B6);

  static Color get pillOnText =>
      _c.primary.computeLuminance() > 0.45 ? const Color(0xFF0B0D10) : white;

  // --- Graph card ---
  static Border? get graphCardBorder =>
      Border.all(color: _mix(_c.surface, _c.text, _dark ? 0.14 : 0.10));
  static Color get graphGrid => _mix(_c.surface, _c.text, _dark ? 0.14 : 0.12);
  static Color get graphPlotFill => _mix(_c.bg, _c.surface, 0.72);
  static Color get graphSetLine =>
      _dark ? const Color(0xFFFAFAFA) : const Color(0xFF6B7280);

  // --- Set-temp wheel ---
  static Color get wheelSheet => _mix(_c.bg, _c.surface, _dark ? 0.2 : 1);

  static Color get shellBorder => _mix(_c.surface, _c.text, _dark ? 0.18 : 0.16);
  static Color get statusBarBg => _mix(_c.bg, _c.surface, 0.8);
  static Color get statusBarBorder => separator;
  static Color get statusBarText => secondaryLabel;

  static LinearGradient get pageGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [bgTop, bgBot],
  );

  static List<BoxShadow> get cardShadow => _dark
      ? const []
      : const [
          BoxShadow(
            color: Color(0x12000000),
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
        ];

  static List<BoxShadow> get segmentedShadow => _dark
      ? const []
      : const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ];

  static List<BoxShadow> get neonGlow => [
    BoxShadow(
      color: tint.withValues(alpha: _dark ? 0.45 : 0.22),
      blurRadius: 16,
      spreadRadius: 0,
    ),
  ];

  static List<BoxShadow> get neonGlowSoft => [
    BoxShadow(
      color: tint.withValues(alpha: _dark ? 0.28 : 0.14),
      blurRadius: 10,
      spreadRadius: 0,
    ),
  ];
}
