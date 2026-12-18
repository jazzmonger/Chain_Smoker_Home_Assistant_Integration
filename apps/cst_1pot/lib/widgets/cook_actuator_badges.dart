import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../automation_semantics.dart';
import '../cook_theme.dart';

/// Width of the left/right icon columns on the home cook gauge row.
/// Width of the left/right icon columns on the home cook gauge row
/// (original 48; labels must never truncate).
const double kCookHomeSideRailWidth = 48;

/// Fixed row height for Fan/Auger/Ign and mirrored right-rail badges.
const double kCookHomeRailRowHeight = 39.0;

const double kCookHomeRailRowGap = 8.0;

/// One row in [cookHomeRailColumn] (empty slots keep height for alignment).
Widget cookHomeRailRow(Widget? child) => SizedBox(
      height: kCookHomeRailRowHeight,
      width: double.infinity,
      child: Center(child: child ?? const SizedBox.shrink()),
    );

/// Three rows aligned with Fan / Auger / Ign on the opposite rail.
Widget cookHomeRailColumn(List<Widget?> rows) {
  assert(rows.length == 3);
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      cookHomeRailRow(rows[0]),
      const SizedBox(height: kCookHomeRailRowGap),
      cookHomeRailRow(rows[1]),
      const SizedBox(height: kCookHomeRailRowGap),
      cookHomeRailRow(rows[2]),
    ],
  );
}

/// Half-width of the widest visible item in a rail column: the 28 px icon box
/// or the label text, whichever is wider. Used to keep the arc 5 px away.
double cookRailContentHalfWidth(
  List<String> labels, {
  TextScaler scaler = TextScaler.noScaling,
}) {
  var w = 28.0;
  for (final l in labels) {
    final tp = TextPainter(
      text: TextSpan(
        text: l,
        style: const TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    if (tp.width > w) w = tp.width;
  }
  // +2 px for glyph overhang / anti-aliasing so the 5 px gap is real.
  return w / 2 + 2;
}

/// Side rail width for the home cook gauge row (left + right label sets).
double cookHomeRailWidth({
  required TextScaler scaler,
  List<String> leftLabels = const ['Fan', 'Auger', 'Ign'],
  List<String> rightLabels = const ['VPN', 'Wi-Fi', 'BLE'],
}) {
  final leftHalf = cookRailContentHalfWidth(leftLabels, scaler: scaler);
  final rightHalf = cookRailContentHalfWidth(rightLabels, scaler: scaler);
  return math.max(kCookHomeSideRailWidth, 2 * math.max(leftHalf, rightHalf));
}

/// Live fan / auger / igniter (hotrod GPIO); tap to toggle when [enabled].
class CookActuatorBadges extends StatelessWidget {
  const CookActuatorBadges({
    super.key,
    required this.fanOn,
    required this.augerOn,
    required this.hotrodOn,
    this.enabled = false,
    this.onFanTap,
    this.onAugerTap,
    this.onIgnTap,
  });

  final bool fanOn;
  final bool augerOn;
  final bool hotrodOn;
  final bool enabled;
  final VoidCallback? onFanTap;
  final VoidCallback? onAugerTap;
  final VoidCallback? onIgnTap;

  static const _yellow = Color(0xFFEAB308);
  static const _hotrodRed = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context) {
    return cookHomeRailColumn([
      _badge(
        icon: null,
        label: 'Fan',
        semanticsLabel: AutomationSemantics.fan,
        color: fanOn ? _yellow : CookTheme.muted,
        customIcon: FanGlyph(color: fanOn ? _yellow : CookTheme.muted),
        onTap: enabled ? onFanTap : null,
      ),
      _badge(
        icon: null,
        label: 'Auger',
        semanticsLabel: AutomationSemantics.auger,
        color: augerOn ? _yellow : CookTheme.muted,
        customIcon: AugerGlyph(color: augerOn ? _yellow : CookTheme.muted),
        onTap: enabled ? onAugerTap : null,
      ),
      _badge(
        icon: Icons.local_fire_department_outlined,
        label: 'Ign',
        semanticsLabel: AutomationSemantics.ign,
        color: hotrodOn ? _hotrodRed : CookTheme.muted,
        onTap: enabled ? onIgnTap : null,
      ),
    ]);
  }

  Widget _badge({
    required IconData? icon,
    required String label,
    required String semanticsLabel,
    required Color color,
    Widget? customIcon,
    VoidCallback? onTap,
  }) {
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 28,
          height: 22,
          child: Center(
            child: customIcon ?? Icon(icon, color: color, size: 22),
          ),
        ),
        Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            color: color,
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
            height: 1.0,
          ),
        ),
      ],
    );
    final child = FittedBox(fit: BoxFit.scaleDown, child: column);
    return Semantics(
      label: semanticsLabel,
      button: true,
      enabled: onTap != null,
      child: ExcludeSemantics(
        child: onTap == null
            ? child
            : Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(8),
                  child: child,
                ),
              ),
      ),
    );
  }
}

/// Four-blade fan (matches panel draw_icon_fan_).
class FanGlyph extends StatelessWidget {
  const FanGlyph({super.key, required this.color, this.size = 24});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size, size),
      painter: _FanGlyphPainter(color),
    );
  }
}

class _FanGlyphPainter extends CustomPainter {
  _FanGlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final cx = size.width / 2;
    final cy = size.height / 2;
    final scale = size.width / 24.0;
    final r0 = 3.0 * scale;
    final r1 = 10.0 * scale;
    const halfW = 0.26;

    canvas.drawCircle(Offset(cx, cy), 2.2 * scale, paint);

    for (var b = 0; b < 4; b++) {
      final mid = b * math.pi / 2;
      final path = Path()
        ..moveTo(cx + r0 * math.cos(mid - halfW), cy + r0 * math.sin(mid - halfW))
        ..lineTo(cx + r1 * math.cos(mid - halfW), cy + r1 * math.sin(mid - halfW))
        ..lineTo(cx + r1 * math.cos(mid), cy + r1 * math.sin(mid))
        ..lineTo(cx + r1 * math.cos(mid + halfW), cy + r1 * math.sin(mid + halfW))
        ..lineTo(cx + r0 * math.cos(mid + halfW), cy + r0 * math.sin(mid + halfW))
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _FanGlyphPainter old) => old.color != color;
}

/// Vertical auger screw (line art), matches panel / marketing glyph.
class AugerGlyph extends StatelessWidget {
  const AugerGlyph({super.key, required this.color, this.size = 22});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(size * 0.5, size),
      painter: _AugerGlyphPainter(color),
    );
  }
}

class _AugerGlyphPainter extends CustomPainter {
  _AugerGlyphPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    final cx = size.width / 2;
    final shaftL = cx - size.width * 0.18;
    final shaftR = cx + size.width * 0.18;

    canvas.drawLine(
      Offset(shaftL, size.height * 0.05),
      Offset(shaftL, size.height * 0.95),
      paint,
    );
    canvas.drawLine(
      Offset(shaftR, size.height * 0.05),
      Offset(shaftR, size.height * 0.95),
      paint,
    );

    for (var i = 0; i < 3; i++) {
      final cy = size.height * (0.22 + i * 0.26);
      final rx = size.width * 0.62;
      final ry = size.height * 0.09;
      final rect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: rx * 2,
        height: ry * 2,
      );
      canvas.drawArc(rect, i.isEven ? 0.1 : 3.25, 2.9, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AugerGlyphPainter old) => old.color != color;
}
