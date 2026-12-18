import 'package:flutter/material.dart';

/// Phone-only color theme. Five roles. Alarm, connected, and the BLE badge
/// are not roles and do not change with the theme.
class AppColorTheme {
  const AppColorTheme({
    required this.id,
    required this.name,
    required this.bg,
    required this.surface,
    required this.primary,
    required this.live,
    required this.text,
    required this.light,
  });

  final String id;
  final String name;
  final Color bg;
  final Color surface;
  final Color primary;
  final Color live;
  final Color text;
  final bool light;

  static const ember = AppColorTheme(
    id: 'ember',
    name: 'Ember Cyan',
    bg: Color(0xFF0B0D10),
    surface: Color(0xFF15191E),
    primary: Color(0xFF22D3EE),
    live: Color(0xFFF5B700),
    text: Color(0xFFF2F4F7),
    light: false,
  );

  static const hickory = AppColorTheme(
    id: 'hickory',
    name: 'Hickory',
    bg: Color(0xFF14100C),
    surface: Color(0xFF211A14),
    primary: Color(0xFFE8833A),
    live: Color(0xFFFFD166),
    text: Color(0xFFF5EDE4),
    light: false,
  );

  static const mesquite = AppColorTheme(
    id: 'mesquite',
    name: 'Mesquite Night',
    bg: Color(0xFF0E0B14),
    surface: Color(0xFF1A1524),
    primary: Color(0xFFB388FF),
    live: Color(0xFFFF9E40),
    text: Color(0xFFEFEAF7),
    light: false,
  );

  static const applewood = AppColorTheme(
    id: 'applewood',
    name: 'Applewood',
    bg: Color(0xFF0D1210),
    surface: Color(0xFF16201B),
    primary: Color(0xFF4ADE80),
    live: Color(0xFFF87171),
    text: Color(0xFFECF5EF),
    light: false,
  );

  static const charcoal = AppColorTheme(
    id: 'charcoal',
    name: 'Charcoal Red',
    bg: Color(0xFF0C0C0C),
    surface: Color(0xFF1A1A1A),
    primary: Color(0xFFEF4444),
    live: Color(0xFFFBBF24),
    text: Color(0xFFF5F5F5),
    light: false,
  );

  static const blueFlame = AppColorTheme(
    id: 'blue-flame',
    name: 'Blue Flame',
    bg: Color(0xFF070B16),
    surface: Color(0xFF101828),
    primary: Color(0xFF3B82F6),
    live: Color(0xFF38BDF8),
    text: Color(0xFFE6EEFB),
    light: false,
  );

  static const daylight = AppColorTheme(
    id: 'daylight',
    name: 'Daylight',
    bg: Color(0xFFF6F4F0),
    surface: Color(0xFFFFFFFF),
    primary: Color(0xFFC2410C),
    live: Color(0xFF0E7490),
    text: Color(0xFF1A1A1A),
    light: true,
  );

  static const all = <AppColorTheme>[
    ember,
    hickory,
    mesquite,
    applewood,
    charcoal,
    blueFlame,
    daylight,
  ];

  static AppColorTheme byId(String? id) {
    for (final theme in all) {
      if (theme.id == id) return theme;
    }
    return ember;
  }
}
