import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../temp_history.dart';
import 'ha_tablet_theme.dart';

class HaTabletGraphSeries {
  const HaTabletGraphSeries({
    required this.id,
    required this.history,
    required this.color,
    this.rightAxis = false,
    this.dashed = false,
  });

  final String id;
  final TempHistory history;
  final Color color;
  final bool rightAxis;
  final bool dashed;
}

/// Dual-axis cook chart: left °F for chamber/set/probes, right °F for firepot.
class HaTabletGraph extends StatelessWidget {
  const HaTabletGraph({
    super.key,
    required this.series,
    required this.window,
    this.elapsedOrigin,
  });

  final List<HaTabletGraphSeries> series;
  final Duration window;
  final DateTime? elapsedOrigin;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _HaTabletGraphPainter(
        series: series,
        window: window,
        elapsedOrigin: elapsedOrigin,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _HaTabletGraphPainter extends CustomPainter {
  _HaTabletGraphPainter({
    required this.series,
    required this.window,
    required this.elapsedOrigin,
  });

  final List<HaTabletGraphSeries> series;
  final Duration window;
  final DateTime? elapsedOrigin;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 36.0;
    const rightPad = 36.0;
    const topPad = 20.0;
    const botPad = 22.0;
    final plot = Rect.fromLTRB(
      leftPad,
      topPad,
      size.width - rightPad,
      size.height - botPad,
    );
    if (plot.width <= 8 || plot.height <= 8) return;

    final end = DateTime.now();
    final start = end.subtract(window);
    var leftMin = 50.0;
    var leftMax = 300.0;
    var rightMin = 0.0;
    var rightMax = 1000.0;

    for (final s in series) {
      for (final sample in s.history.samples) {
        if (sample.at.isBefore(start) || sample.at.isAfter(end)) continue;
        if (s.rightAxis) {
          rightMax = math.max(rightMax, (sample.f / 100).ceil() * 100.0);
        } else {
          leftMin = math.min(leftMin, (sample.f / 25).floor() * 25.0);
          leftMax = math.max(leftMax, (sample.f / 25).ceil() * 25.0);
        }
      }
    }
    if (leftMax - leftMin < 50) leftMax = leftMin + 50;

    final grid = Paint()
      ..color = HaTabletTheme.line
      ..strokeWidth = 1;
    final leftStyle = const TextStyle(
      color: HaTabletTheme.gold,
      fontSize: 10,
      fontWeight: FontWeight.w600,
    );
    final rightStyle = const TextStyle(
      color: HaTabletTheme.fire,
      fontSize: 10,
      fontWeight: FontWeight.w600,
    );
    final timeStyle = const TextStyle(
      color: HaTabletTheme.muted,
      fontSize: 10,
    );

    for (var i = 0; i <= 5; i++) {
      final t = i / 5;
      final y = plot.bottom - plot.height * t;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      final lv = leftMin + (leftMax - leftMin) * t;
      final rv = rightMin + (rightMax - rightMin) * t;
      _text(canvas, lv.round().toString(), Offset(2, y - 6), leftStyle);
      _text(
        canvas,
        rv.round().toString(),
        Offset(plot.right + 4, y - 6),
        rightStyle,
      );
    }

    final origin = elapsedOrigin ?? start;
    for (var i = 0; i <= 6; i++) {
      final t = i / 6;
      final x = plot.left + plot.width * t;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), grid);
      final at = start.add(Duration(
        milliseconds: (window.inMilliseconds * t).round(),
      ));
      final label = elapsedOrigin != null
          ? _elapsedLabel(at.difference(origin), window)
          : _agoLabel(end.difference(at), window);
      _text(canvas, label, Offset(x - 8, plot.bottom + 4), timeStyle);
    }

    _text(canvas, '°F', Offset(8, 2), leftStyle);
    _text(canvas, '°F', Offset(size.width - 22, 2), rightStyle);

    for (final s in series) {
      _drawSeries(
        canvas,
        plot,
        s,
        start,
        end,
        s.rightAxis ? rightMin : leftMin,
        s.rightAxis ? rightMax : leftMax,
      );
    }
  }

  void _drawSeries(
    Canvas canvas,
    Rect plot,
    HaTabletGraphSeries series,
    DateTime start,
    DateTime end,
    double minV,
    double maxV,
  ) {
    final spanMs = end.difference(start).inMilliseconds;
    if (spanMs <= 0 || maxV <= minV) return;
    final buckets = <int, List<double>>{};
    for (final sample in series.history.samples) {
      if (sample.at.isBefore(start) || sample.at.isAfter(end)) continue;
      final x = plot.left +
          plot.width *
              (sample.at.difference(start).inMilliseconds / spanMs);
      buckets.putIfAbsent(x.round(), () => <double>[]).add(sample.f);
    }
    if (buckets.isEmpty) return;
    final xs = buckets.keys.toList()..sort();
    final path = Path();
    Offset? last;
    for (var i = 0; i < xs.length; i++) {
      final vals = buckets[xs[i]]!;
      final avg = vals.reduce((a, b) => a + b) / vals.length;
      final y = plot.bottom -
          plot.height * ((avg - minV) / (maxV - minV)).clamp(0.0, 1.0);
      final pt = Offset(xs[i].toDouble(), y);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
      last = pt;
    }
    final paint = Paint()
      ..color = series.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = series.dashed ? 1.6 : 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (series.dashed) {
      _drawDashed(canvas, path, paint);
    } else {
      canvas.drawPath(path, paint);
    }
    if (last != null) {
      canvas.drawCircle(last, 3.4, Paint()..color = series.color);
    }
  }

  void _drawDashed(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      const dash = 6.0;
      const gap = 4.0;
      while (dist < metric.length) {
        final next = math.min(dist + dash, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dash + gap;
      }
    }
  }

  String _elapsedLabel(Duration elapsed, Duration window) {
    if (window.inMinutes <= 60) {
      final h = elapsed.inHours;
      final m = elapsed.inMinutes % 60;
      return '$h:${m.toString().padLeft(2, '0')}';
    }
    if (window.inHours <= 4) {
      return '${elapsed.inHours}h${(elapsed.inMinutes % 60).toString().padLeft(2, '0')}';
    }
    return '${elapsed.inHours}h';
  }

  String _agoLabel(Duration ago, Duration window) {
    if (window.inMinutes <= 60) return '${ago.inMinutes}m';
    if (ago.inMinutes < 60) return '${ago.inMinutes}m';
    return '${ago.inHours}h';
  }

  void _text(Canvas canvas, String text, Offset at, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(covariant _HaTabletGraphPainter oldDelegate) => true;
}
