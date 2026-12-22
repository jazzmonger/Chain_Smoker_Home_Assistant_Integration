import 'package:flutter/material.dart';

/// Dark tablet tokens matching the approved v9 dashboard mockup.
abstract final class HaTabletTheme {
  static const bg = Color(0xFF07090C);
  static const panel = Color(0xFF10141A);
  static const card = Color(0xFF12171E);
  static const cardAlt = Color(0xFF161C24);
  static const line = Color(0xFF2A3340);
  static const fg = Color(0xFFF4F7FA);
  static const muted = Color(0xFF8B95A3);
  static const cyan = Color(0xFF2EE6F0);
  static const cyanDim = Color(0xFF149AA3);
  static const gold = Color(0xFFE8C547);
  static const fire = Color(0xFFFF7A3C);
  static const heat = Color(0xFF2EE6F0);
  static const connected = Color(0xFFF5C542);
  static const alarm = Color(0xFFF5B942);
  static const done = Color(0xFF34D399);
  static const pelletStart = Color(0xFF22D3EE);
  static const pelletEnd = Color(0xFF2DD4BF);
  static const probeCyan = Color(0xFF22D3EE);
  static const probeBlue = Color(0xFF60A5FA);
  static const setGray = Color(0xFFD4D4D8);

  static const leftWidth = 292.0;
  static const rightWidth = 268.0;

  static BoxDecoration cardBox({Color? border, double radius = 18}) {
    return BoxDecoration(
      color: card,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: border ?? line, width: 1),
    );
  }
}
