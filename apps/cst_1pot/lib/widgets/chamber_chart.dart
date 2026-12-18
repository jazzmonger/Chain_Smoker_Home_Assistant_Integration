import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../temp_history.dart';
import 'chart_x_zoom_buttons.dart';

class ChamberChart extends StatelessWidget {
  const ChamberChart({
    super.key,
    required this.history,
    required this.window,
    required this.onZoomIn,
    required this.onZoomOut,
    this.setpointF,
  });

  final TempHistory history;
  final Duration window;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final double? setpointF;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 180,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomPaint(
              painter: _ChamberPainter(
                history: history,
                window: window,
                setpointF: setpointF,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          ChartXZoomButtons(onZoomIn: onZoomIn, onZoomOut: onZoomOut),
        ],
      ),
    );
  }
}

class _ChamberPainter extends CustomPainter {
  _ChamberPainter({
    required this.history,
    required this.window,
    this.setpointF,
  });

  final TempHistory history;
  final Duration window;
  final double? setpointF;

  static Color get _chamberColor => CookTheme.chamberYellow;
  static const _setpointColor = Color(0xFFFAFAFA);
  static const _grid = Color(0xFF2A2F38);
  static const _label = Color(0xFF9CA3AF);

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const bottomPad = 28.0;
    const topPad = 8.0;
    final plot = Rect.fromLTWH(
      leftPad,
      topPad,
      size.width - leftPad - ChartXZoomButtons.columnWidth - 4,
      size.height - topPad - bottomPad,
    );
    final range = history.yRangeForWindow(window);
    final yMin = range.min;
    final yMax = range.max;
    final now = DateTime.now();
    final cutoff = now.subtract(window);

    final tp = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i <= 4; i++) {
      final t = i / 4;
      final y = plot.bottom - t * plot.height;
      canvas.drawLine(
        Offset(plot.left, y),
        Offset(plot.right, y),
        Paint()..color = _grid,
      );
      final v = yMin + (yMax - yMin) * t;
      tp.text = TextSpan(
        text: v.round().toString(),
        style: const TextStyle(color: _label, fontSize: 9, height: 1),
      );
      tp.layout();
      tp.paint(canvas, Offset(2, y - tp.height / 2));
    }

    for (var i = 0; i <= 4; i++) {
      final t = i / 4;
      final x = plot.left + t * plot.width;
      final age = window * (1 - t);
      final label = _timeLabel(age);
      tp.text = TextSpan(
        text: label,
        style: const TextStyle(color: _label, fontSize: 9, height: 1),
      );
      tp.layout();
      tp.paint(canvas, Offset(x - tp.width / 2, plot.bottom + 4));
    }

    tp.text = const TextSpan(
      text: 'Time',
      style: TextStyle(color: _label, fontSize: 9, fontWeight: FontWeight.w600),
    );
    tp.layout();
    tp.paint(
      canvas,
      Offset(plot.left + plot.width / 2 - tp.width / 2, size.height - 12),
    );

    final pts = <Offset>[];
    for (final s in history.samples) {
      if (s.at.isBefore(cutoff)) continue;
      final tx = s.at.difference(cutoff).inMilliseconds / window.inMilliseconds;
      final ty = (s.f - yMin) / (yMax - yMin);
      if (!tx.isFinite || !ty.isFinite) continue;
      pts.add(
        Offset(
          plot.left + tx.clamp(0, 1) * plot.width,
          plot.bottom - ty.clamp(0, 1) * plot.height,
        ),
      );
    }

    if (pts.length >= 2) {
      final path = Path();
      path.moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        path.lineTo(pts[i].dx, pts[i].dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = _chamberColor
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke,
      );
    }

    if (setpointF != null && setpointF!.isFinite) {
      final ty = ((setpointF! - yMin) / (yMax - yMin)).clamp(0.0, 1.0);
      final y = plot.bottom - ty * plot.height;
      _drawDashedLine(
        canvas,
        Offset(plot.left, y),
        Offset(plot.right, y),
        _setpointColor,
      );
    }
  }

  String _timeLabel(Duration age) {
    if (age.inSeconds <= 30) return 'now';
    if (age.inMinutes < 60) return '-${age.inMinutes}m';
    return '-${age.inHours}h';
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Color color) {
    const dash = 6.0;
    const gap = 4.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len == 0) return;
    final ux = dx / len;
    final uy = dy / len;
    var dist = 0.0;
    while (dist < len) {
      final start = dist;
      final end = math.min(dist + dash, len);
      canvas.drawLine(
        Offset(a.dx + ux * start, a.dy + uy * start),
        Offset(a.dx + ux * end, a.dy + uy * end),
        paint,
      );
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _ChamberPainter old) =>
      old.history != history ||
      old.window != window ||
      old.setpointF != setpointF;
}
