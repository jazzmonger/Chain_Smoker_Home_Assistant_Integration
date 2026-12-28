import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../cook_theme.dart';
import '../temp_units.dart';
import 'set_temp_wheel.dart';

/// Shared horseshoe geometry for paint + overlay text.
///
/// The arc is sized from the available width so that its outer edge sits
/// [edgeGap] logical px from the side rails (Auger column on the left, Local
/// column on the right). If the height is tighter, the radius shrinks to fit.
class GaugeGeometry {
  GaugeGeometry._(this.center, this.radius);

  factory GaugeGeometry(Size size) {
    // Arc opens DOWNWARD (top horseshoe): it spans from r above the centre
    // to r*sin(openAngle) below it. Keep the whole stroke inside the box.
    final rW = size.width / 2 - edgeGap - outerExtent;
    final rH = (size.height - 2 * outerExtent) / (1 + _topRise);
    final r = math.max(20.0, math.min(rW, rH));
    final cy = outerExtent + r;
    return GaugeGeometry._(Offset(size.width / 2, cy), r);
  }

  final Offset center;
  final double radius;

  static const trackW = 14.0;
  static const lineW = 7.0;

  /// Gap between the arc's outer edge and the side rails.
  static const edgeGap = 5.0;

  /// Distance from [radius] to the outermost painted pixel (SET line).
  static const outerExtent = trackW / 2 + lineW / 2;

  /// Distance from [radius] to the innermost painted pixel (chamber line).
  static const innerExtent = trackW / 2 + lineW / 2;

  /// Arc starts this many radians above horizontal on each side.
  static const openAngle = 0.38;
  static final double _topRise = math.sin(openAngle);

  /// Height needed to draw the full arc at [width] (no clipping).
  static double preferredHeight(double width) {
    final r = width / 2 - edgeGap - outerExtent;
    return r * (1 + _topRise) + 2 * outerExtent;
  }

  double get innerRadius => radius - trackW / 2;

  /// Inner edge of the painted chamber line.
  double get innerEdge => radius - innerExtent;

  /// Lowest painted point of the arc (its two ends).
  double get arcBottom => center.dy + radius * _topRise + outerExtent;

  /// SET arc sweep angles (matches [_GaugePainter]).
  static double get arcStartAngle => math.pi - openAngle;

  static double get arcSweepAngle => math.pi + 2 * openAngle;

  /// Map touch in arc-local coords to setpoint F (5 F steps), or null if off the stroke.
  static double? setpointFromLocalPoint(Offset local, Size size) {
    final geom = GaugeGeometry(size);
    final dx = local.dx - geom.center.dx;
    final dy = local.dy - geom.center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    const hitSlop = 28.0;
    if (dist < geom.radius - trackW - hitSlop ||
        dist > geom.radius + trackW + hitSlop) {
      return null;
    }
    final frac = arcFractionFromAngle(math.atan2(dy, dx));
    if (frac == null) return null;
    return setpointFromArcFraction(frac);
  }

  /// Fraction 0..1 along the SET arc from a canvas angle (radians).
  static double? arcFractionFromAngle(double angle) {
    var rel = angle - arcStartAngle;
    while (rel < -0.05) {
      rel += 2 * math.pi;
    }
    while (rel > arcSweepAngle + 0.05) {
      rel -= 2 * math.pi;
    }
    if (rel < 0 || rel > arcSweepAngle) return null;
    return (rel / arcSweepAngle).clamp(0.0, 1.0);
  }

  static double setpointFromArcFraction(double frac) {
    final t = frac.clamp(0.0, 1.0);
    final span = SetTempWheel.maxF - SetTempWheel.minF;
    final raw = SetTempWheel.minF + t * span;
    final stepped =
        (raw / SetTempWheel.stepF).round() * SetTempWheel.stepF;
    return stepped.clamp(SetTempWheel.minF, SetTempWheel.maxF);
  }

  static double setArcFraction(double setpointF) {
    final span = SetTempWheel.maxF - SetTempWheel.minF;
    if (span <= 0) return 0;
    return ((setpointF - SetTempWheel.minF) / span).clamp(0.03, 1.0);
  }

  /// While dragging, map finger angle to setpoint even if radius is off the stroke.
  static double setpointFromLocalPointDragging(Offset local, Size size) {
    final geom = GaugeGeometry(size);
    final dx = local.dx - geom.center.dx;
    final dy = local.dy - geom.center.dy;
    final angle = math.atan2(dy, dx);
    var rel = angle - arcStartAngle;
    while (rel < -0.05) {
      rel += 2 * math.pi;
    }
    while (rel > arcSweepAngle + 0.05) {
      rel -= 2 * math.pi;
    }
    final clamped = rel.clamp(0.0, arcSweepAngle);
    return setpointFromArcFraction(clamped / arcSweepAngle);
  }
}

/// Typography inside the horseshoe (chamber / FirePot / SET row).
///
/// Tuned for ~390 logical px shortest side (iPhone). Grows with the arc.
/// A wider phone grows these sizes again through [PhoneTextScale], once.
class GaugeInteriorTypography {
  GaugeInteriorTypography._(this.innerEdge, this.scale);

  factory GaugeInteriorTypography(double innerEdge) {
    const refInner = 115.0;
    final arc = (innerEdge / refInner).clamp(0.92, 1.5);
    return GaugeInteriorTypography._(innerEdge, arc);
  }

  final double innerEdge;
  final double scale;

  double get chamberValueFont => (innerEdge * 0.40).clamp(24.0, 80.0);

  double get chamberLabelFont => (9.0 * scale).clamp(9.0, 15.0);

  double get firepotFont => (12.0 * scale).clamp(11.0, 22.0);

  double get setpointFont => (32.0 * scale).clamp(28.0, 50.0);

  double get gapAfterValue => 5.0 * scale;

  double get gapAfterChamberLabel => 4.0 * scale;

  TextStyle chamberLabelStyle() => TextStyle(
    color: CookTheme.muted,
    fontSize: chamberLabelFont,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.4,
    height: 1.0,
  );

  TextStyle firepotStyle() => TextStyle(
    color: CookTheme.firepot,
    fontSize: firepotFont,
    fontWeight: FontWeight.w700,
    height: 1.1,
  );
}

/// Chamber gauge (horseshoe opening downward): three rings — dark track,
/// outer cyan SET progress, inner yellow chamber progress. FirePot is text
/// only (matches panel `draw_gauge_arc`; never a third temperature arc).
///
/// Side rails keep their full width ([railWidth], never truncated). The arc
/// takes the space left between the rails' visible content (icons/labels)
/// with [GaugeGeometry.edgeGap] px of clearance, and shrinks to fit.
/// [topBadge] sits top-centre just inside the arc.
class CookGauge extends StatelessWidget {
  const CookGauge({
    super.key,
    required this.chamberF,
    required this.firepotF,
    this.showFirepot = true,
    this.firepotSensorError = false,
    required this.setpointF,
    this.unitsFahrenheit = true,
    this.onTap,
    this.leftRail,
    this.rightRail,
    this.railWidth = 0,
    this.leftContentHalfWidth = 0,
    this.rightContentHalfWidth = 0,
    this.topBadge,
    this.typography,
    this.setpointDragEnabled = false,
    this.onSetpointDrag,
    this.onSetpointDragEnd,
  });

  final double? chamberF;
  final double? firepotF;
  final bool showFirepot;
  final bool firepotSensorError;
  final double setpointF;
  final bool unitsFahrenheit;
  final VoidCallback? onTap;
  final bool setpointDragEnabled;
  final ValueChanged<double>? onSetpointDrag;
  final ValueChanged<double>? onSetpointDragEnd;
  final Widget? leftRail;
  final Widget? rightRail;
  final double railWidth;

  /// Half the width of the widest visible item in each rail (centred in it).
  final double leftContentHalfWidth;
  final double rightContentHalfWidth;
  final Widget? topBadge;

  /// When null, derived from arc size and screen in [build].
  final GaugeInteriorTypography? typography;

  static const _margin = 5.0;

  /// Horizontal space available to the arc box for a given row width.
  static double arcBoxWidth(
    double rowWidth,
    double railWidth,
    double leftHalf,
    double rightHalf,
  ) => rowWidth - (railWidth / 2 + leftHalf) - (railWidth / 2 + rightHalf);

  static GaugeInteriorTypography typographyFor(
    double rowWidth,
    double railWidth,
    double leftHalf,
    double rightHalf,
  ) {
    final w = arcBoxWidth(rowWidth, railWidth, leftHalf, rightHalf);
    final arcH = GaugeGeometry.preferredHeight(w);
    final g = GaugeGeometry(Size(w, arcH));
    return GaugeInteriorTypography(g.innerEdge);
  }

  static double _lineH(String t, TextStyle st, TextScaler scaler) =>
      (TextPainter(
        text: TextSpan(text: t, style: st),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout()).height;

  /// Measured heights: value line, CHAMBER line, FirePot line.
  static ({double value, double group}) _groupMetrics(
    GaugeInteriorTypography type,
    TextScaler scaler,
  ) {
    final font = type.chamberValueFont;
    final v = _lineH(
      '888 F',
      TextStyle(fontSize: font, fontWeight: FontWeight.w800, height: 1.0),
      scaler,
    );
    final g =
        v +
        type.gapAfterValue +
        _lineH('CHAMBER', type.chamberLabelStyle(), scaler) +
        type.gapAfterChamberLabel +
        _lineH('FirePot 888 F', type.firepotStyle(), scaler);
    return (value: v, group: g);
  }

  /// Top of the value/CHAMBER/FirePot group: value centred on the arc
  /// centre, but lifted so the whole group ends at the arc ends' level
  /// (keeps the SET row below fully clear).
  static double _groupTop(
    GaugeGeometry g,
    GaugeInteriorTypography type,
    TextScaler scaler,
  ) {
    final m = _groupMetrics(type, scaler);
    final arcEndsY = g.arcBottom - GaugeGeometry.outerExtent;
    // +10 px: Jeff asked for the group a little lower (SET row moves with
    // the gauge height, so it stays clear).
    return math.min(g.center.dy - m.value / 2, arcEndsY - m.group) + 10;
  }

  /// Total height the gauge needs (arc + text group, nothing clipped).
  static double preferredHeight(
    double rowWidth,
    double railWidth,
    double leftHalf,
    double rightHalf,
    GaugeInteriorTypography typography, {
    TextScaler scaler = TextScaler.noScaling,
  }) {
    final w = arcBoxWidth(rowWidth, railWidth, leftHalf, rightHalf);
    final arcH = GaugeGeometry.preferredHeight(w);
    final g = GaugeGeometry(Size(w, arcH));
    final groupBottom =
        _groupTop(g, typography, scaler) +
        _groupMetrics(typography, scaler).group;
    return math.max(arcH, groupBottom) + 4;
  }

  /// Absolute F sweep for both SET and chamber arcs (panel kGaugeArcTempLoF/HiF).
  static const arcTempLoF = 140.0;
  static const arcTempHiF = 450.0;

  static double _arcProgress(double? tempF) {
    if (tempF == null || !tempF.isFinite || tempF <= 50) return 0;
    final span = arcTempHiF - arcTempLoF;
    if (span <= 0) return 0;
    return ((tempF - arcTempLoF) / span).clamp(0.03, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final chamber = chamberF;
    final firepot = firepotF;
    Widget gauge = LayoutBuilder(
      builder: (context, constraints) {
        final rowW = constraints.maxWidth;
        final h = constraints.maxHeight;
        final arcLeft = railWidth / 2 + leftContentHalfWidth;
        final arcW = arcBoxWidth(
          rowW,
          railWidth,
          leftContentHalfWidth,
          rightContentHalfWidth,
        );
        final arcH = math.min(h, GaugeGeometry.preferredHeight(arcW));
        final size = Size(arcW, arcH);
        final geom = GaugeGeometry(size);
        final u = unitsFahrenheit;
        final firepotText = firepotSensorError
            ? 'FIREPOT Sensor ERROR'
            : firepot == null
                ? 'FirePot --'
                : 'FirePot ${TempUnits.format(firepot, u)}';

        final type =
            typography ?? GaugeInteriorTypography(geom.innerEdge);
        final valueFont = type.chamberValueFont;
        final scaler = MediaQuery.textScalerOf(context);
        final groupTop = _groupTop(geom, type, scaler);
        // Chord of the inner edge at the value's top line (highest point).
        final valueTopRise = geom.center.dy - groupTop;
        final halfChord = math.sqrt(
          math.max(0, geom.innerEdge * geom.innerEdge - valueTopRise * valueTopRise),
        );
        final valueMaxW = math.max(40.0, 2 * (halfChord - _margin));

        final group = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: valueMaxW,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  chamber == null
                      ? '--'
                      : TempUnits.format(chamber, u, includeUnit: true),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: TextStyle(
                    color: chamber == null ? CookTheme.muted : CookTheme.fg,
                    fontSize: valueFont,
                    fontWeight: FontWeight.w800,
                    height: 1.0,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
            ),
            SizedBox(height: type.gapAfterValue),
            Text('CHAMBER', style: type.chamberLabelStyle()),
            if (showFirepot || firepotSensorError) ...[
              SizedBox(height: type.gapAfterChamberLabel),
              firepotSensorError
                  ? SizedBox(
                      width: valueMaxW,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          firepotText,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          style: type.firepotStyle(),
                        ),
                      ),
                    )
                  : Text(firepotText, style: type.firepotStyle()),
            ],
          ],
        );

        // Value centred on the arc centre; CHAMBER/FirePot 5 px under it.
        final cx = arcLeft + arcW / 2;
        // Rails centred on the arc's widest line (its centre).
        final railAlignY = h <= 0
            ? 0.0
            : ((geom.center.dy - h / 2) / (h / 2)).clamp(-1.0, 1.0);

        return SizedBox(
          width: rowW,
          height: h,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: arcLeft,
                top: 0,
                width: arcW,
                height: arcH,
                child: _ArcSetpointDrag(
                  enabled: setpointDragEnabled,
                  arcSize: size,
                  onDrag: onSetpointDrag,
                  onDragEnd: onSetpointDragEnd,
                  child: CustomPaint(
                    size: size,
                    painter: _GaugePainter(
                      setFrac: GaugeGeometry.setArcFraction(setpointF),
                      chamberFrac: chamber == null
                          ? null
                          : _arcProgress(chamber),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: cx - valueMaxW / 2 - 20,
                width: valueMaxW + 40,
                top: groupTop,
                // The chamber reading sits on the dial. Let a swipe on that
                // text reach the setpoint drag target underneath.
                child: IgnorePointer(child: Center(child: group)),
              ),
              if (topBadge != null)
                Positioned(
                  left: cx - 90,
                  width: 180,
                  top: GaugeGeometry.outerExtent * 2 + 6,
                  child: Center(child: topBadge!),
                ),
              if (leftRail != null)
                Positioned(
                  left: -6,
                  width: railWidth + 6,
                  top: -10,
                  height: h,
                  child: Align(
                    alignment: Alignment(0, railAlignY),
                    child: Transform.translate(
                      offset: const Offset(-3, 0),
                      child: leftRail!,
                    ),
                  ),
                ),
              if (rightRail != null)
                Positioned(
                  right: 0,
                  width: railWidth,
                  top: -10,
                  height: h,
                  child: Align(
                    alignment: Alignment(0, railAlignY),
                    child: rightRail!,
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (onTap == null) return gauge;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: gauge,
    );
  }
}

class _ArcSetpointDrag extends StatefulWidget {
  const _ArcSetpointDrag({
    required this.enabled,
    required this.arcSize,
    required this.child,
    this.onDrag,
    this.onDragEnd,
  });

  final bool enabled;
  final Size arcSize;
  final Widget child;
  final ValueChanged<double>? onDrag;
  final ValueChanged<double>? onDragEnd;

  @override
  State<_ArcSetpointDrag> createState() => _ArcSetpointDragState();
}

class _ArcSetpointDragState extends State<_ArcSetpointDrag> {
  double? _lastSent;
  int? _pointer;
  var _panning = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled ||
        (widget.onDrag == null && widget.onDragEnd == null)) {
      return widget.child;
    }
    // Pointer events, not a pan gesture. iPad Safari and the HA iframe often
    // cancel Flutter pan recognizers, so a swipe never changes the setpoint.
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _pointer = e.pointer;
        _panning = true;
        _lastSent = null;
        _handle(e.localPosition);
      },
      onPointerMove: (e) {
        if (!_panning || e.pointer != _pointer) return;
        _handle(e.localPosition);
      },
      onPointerUp: (e) {
        if (e.pointer != _pointer) return;
        _finish(commit: true);
      },
      onPointerCancel: (e) {
        if (e.pointer != _pointer) return;
        // A cancelled touch still keeps the last dial value.
        _finish(commit: true);
      },
      child: widget.child,
    );
  }

  void _finish({required bool commit}) {
    if (!_panning) return;
    _panning = false;
    _pointer = null;
    final sent = _lastSent;
    _lastSent = null;
    if (commit && sent != null) {
      widget.onDragEnd?.call(sent);
    }
  }

  void _handle(Offset local) {
    final v = _panning
        ? GaugeGeometry.setpointFromLocalPointDragging(local, widget.arcSize)
        : GaugeGeometry.setpointFromLocalPoint(local, widget.arcSize);
    if (v == null) return;
    if (_lastSent != null && (v - _lastSent!).abs() < SetTempWheel.stepF - 0.1) {
      return;
    }
    _lastSent = v;
    try {
      HapticFeedback.selectionClick();
    } catch (_) {}
    widget.onDrag?.call(v);
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({required this.setFrac, required this.chamberFrac});

  final double setFrac;
  final double? chamberFrac;

  @override
  void paint(Canvas canvas, Size size) {
    final geom = GaugeGeometry(size);
    final cx = geom.center.dx;
    final cy = geom.center.dy;
    final r = geom.radius;
    // Flutter angles: 0 = right, positive sweep is clockwise.
    const start = math.pi - GaugeGeometry.openAngle;
    const sweep = math.pi + 2 * GaugeGeometry.openAngle;
    const trackW = GaugeGeometry.trackW;

    void stroke(double radius, double sw, Color color, double width) {
      if (sw <= 0) return;
      canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, cy), radius: radius),
        start,
        sw,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true,
      );
    }

    final trackColor = CookTheme.gaugeTrack;
    final progressW = trackW / 2;

    // 1) Full track (background ring).
    stroke(r, sweep, trackColor, trackW);

    // 2) Outer SET progress, outer half of the annulus.
    if (setFrac > 0) {
      stroke(
        r + trackW / 4,
        sweep * setFrac,
        CookTheme.setArcColor,
        progressW,
      );
    }

    // 3) Inner chamber progress (yellow), inner half of the annulus — not FirePot.
    final ch = chamberFrac;
    if (ch != null && ch > 0) {
      stroke(r - trackW / 4, sweep * ch, CookTheme.chamberYellow, progressW);
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter old) =>
      old.setFrac != setFrac || old.chamberFrac != chamberFrac;
}
