import 'package:flutter/material.dart';

/// Cielo-style onboarding: black canvas, gray cards, cyan accents.
abstract final class OnboardingTheme {
  static const bg = Color(0xFF000000);
  static const card = Color(0xFF2C2C2E);
  static const cardBorder = Color(0xFF3A3A3C);
  static const text = Color(0xFFFFFFFF);
  static const muted = Color(0xFF8E8E93);
  static const accent = Color(0xFF0A84FF);
  static const fieldFill = Color(0xFF1C1C1E);
  static const pillButton = Color(0xFF3A3A3C);
  static const error = Color(0xFFFF453A);
  static const ring = Color(0xFF32ADE6);

  static const titleStyle = TextStyle(
    color: text,
    fontSize: 22,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );

  static const subtitleStyle = TextStyle(
    color: muted,
    fontSize: 15,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );

  /// Portal / form screens — keep fields visible above the keyboard.
  static const compactSubtitleStyle = TextStyle(
    color: muted,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.25,
  );

  static const smallLinkStyle = TextStyle(
    color: muted,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    decoration: TextDecoration.underline,
    decorationColor: muted,
  );

  static const linkStyle = TextStyle(
    color: text,
    fontSize: 17,
    fontWeight: FontWeight.w500,
    decoration: TextDecoration.underline,
    decorationColor: text,
  );

  static InputDecoration fieldDecoration({
    required String hint,
    Widget? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: muted, fontSize: 16),
      filled: true,
      fillColor: fieldFill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: accent, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: accent, width: 1.5),
      ),
      suffixIcon: suffix,
    );
  }
}
