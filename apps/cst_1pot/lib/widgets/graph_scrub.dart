import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Shared All Temps / Control graph scrub: time stamp, series tags, stacking.
abstract final class GraphScrub {
  static String formatInspectTime(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    final ap = t.hour >= 12 ? 'p' : 'a';
    return '$h:$m$ap';
  }

  static String shortLabel(String label) {
    final t = label.trim();
    if (t.length <= 10) return t;
    final first = t.split(RegExp(r'\s+')).first;
    if (first.length <= 12) return first;
    return '${t.substring(0, 9)}...';
  }

  static String seriesLabel(String label) {
    final t = shortLabel(label);
    if (t.length <= 8) return t;
    return '${t.substring(0, 7)}...';
  }

  static String valueTag(String label, String formattedTemp) =>
      '${seriesLabel(label)} $formattedTemp';

  /// Finger left is the start of the trace. Newer time is to the right.
  /// Returns 1 at the left edge and 0 at the right edge.
  static double? fracFromLocalX({
    required double x,
    required double plotLeft,
    required double plotWidth,
  }) {
    if (plotWidth <= 0) return null;
    if (x < plotLeft || x > plotLeft + plotWidth) return null;
    return (1 - (x - plotLeft) / plotWidth).clamp(0.0, 1.0);
  }

  static double scrubX({
    required Rect plot,
    required double? scrubFrac,
    required double? newestFromLeft,
  }) {
    final clamped = scrubFrac?.clamp(0.0, 1.0);
    final fromLeft = clamped == null ? newestFromLeft : (1.0 - clamped);
    if (fromLeft == null) return plot.left;
    return plot.left + fromLeft.clamp(0.0, 1.0) * plot.width;
  }

  static DateTime inspectTime({
    required DateTime axisOrigin,
    required Duration window,
    required double? scrubFrac,
    required DateTime? newest,
  }) {
    final clamped = scrubFrac?.clamp(0.0, 1.0);
    if (clamped == null) return newest ?? axisOrigin;
    final fromLeft = 1.0 - clamped;
    return axisOrigin.add(
      Duration(milliseconds: (fromLeft * window.inMilliseconds).round()),
    );
  }
}

class GraphScrubHit {
  const GraphScrubHit({
    required this.color,
    required this.tempF,
    required this.anchorY,
    required this.text,
  });

  final Color color;
  final double tempF;
  final double anchorY;
  final String text;
}

/// Vertical inspect line, intersection dots, stacked series tags, and time.
void paintGraphScrubOverlay({
  required Canvas canvas,
  required Rect plot,
  required double scrubX,
  required bool active,
  required DateTime inspectTime,
  required List<GraphScrubHit> hits,
  required TextScaler scaler,
  required TextStyle timeStyle,
  Color lineColor = Colors.white,
  Color labelFill = const Color(0xFF0F1419),
}) {
  canvas.save();
  canvas.clipRect(plot);
  canvas.drawLine(
    Offset(scrubX, plot.top),
    Offset(scrubX, plot.bottom),
    Paint()
      ..color = lineColor.withValues(alpha: active ? 0.55 : 0.35)
      ..strokeWidth = 1,
  );
  for (final hit in hits) {
    canvas.drawCircle(
      Offset(scrubX, hit.anchorY),
      2.5,
      Paint()..color = hit.color,
    );
  }
  canvas.restore();

  paintGraphScrubValueLabels(
    canvas,
    plot: plot,
    scrubX: scrubX,
    hits: hits,
    scaler: scaler,
    fill: labelFill,
  );

  if (active) {
    final tp = TextPainter(
      text: TextSpan(
        text: GraphScrub.formatInspectTime(inspectTime),
        style: timeStyle,
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    var dx = scrubX - tp.width / 2;
    dx = dx.clamp(plot.left, math.max(plot.left, plot.right - tp.width));
    tp.paint(canvas, Offset(dx, plot.top + 2));
  }
}

/// Labels at the scrub line: Y follows each series; nudge apart if overlapping.
void paintGraphScrubValueLabels(
  Canvas canvas, {
  required Rect plot,
  required double scrubX,
  required List<GraphScrubHit> hits,
  required TextScaler scaler,
  Color fill = const Color(0xFF0F1419),
}) {
  if (hits.isEmpty) return;

  const minStackGap = 15.0;
  final minY = plot.top + 2;
  final maxY = plot.bottom - 4;

  final sorted = hits.toList()..sort((a, b) => a.anchorY.compareTo(b.anchorY));

  const style = TextStyle(
    fontSize: 8,
    fontWeight: FontWeight.w600,
    height: 1.1,
  );

  final layouts = <TextPainter>[];
  for (final hit in sorted) {
    final tp = TextPainter(
      text: TextSpan(
        text: hit.text,
        style: style.copyWith(color: hit.color),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: plot.width * 0.42);
    layouts.add(tp);
  }

  final ys = sorted.map((e) => e.anchorY).toList();
  for (var i = 1; i < ys.length; i++) {
    final gap = math.max(minStackGap, layouts[i - 1].height + 4);
    if (ys[i] < ys[i - 1] + gap) {
      ys[i] = ys[i - 1] + gap;
    }
  }
  if (ys.isNotEmpty && ys.last > maxY) {
    ys[ys.length - 1] = maxY;
    for (var i = ys.length - 2; i >= 0; i--) {
      final gap = math.max(minStackGap, layouts[i + 1].height + 4);
      final next = ys[i + 1] - gap;
      if (ys[i] > next) ys[i] = next;
    }
  }
  if (ys.isNotEmpty && ys.first < minY) {
    ys[0] = minY;
    for (var i = 1; i < ys.length; i++) {
      final gap = math.max(minStackGap, layouts[i - 1].height + 4);
      if (ys[i] < ys[i - 1] + gap) {
        ys[i] = ys[i - 1] + gap;
      }
    }
  }

  canvas.save();
  canvas.clipRect(plot);

  for (var i = 0; i < sorted.length; i++) {
    final tp = layouts[i];
    final labelH = tp.height;
    final y = ys[i].clamp(minY, maxY) - labelH / 2;

    var labelX = scrubX + 5;
    if (labelX + tp.width > plot.right - 2) {
      labelX = scrubX - tp.width - 5;
    }
    labelX = labelX.clamp(plot.left + 2, plot.right - tp.width - 2);

    final bg = RRect.fromRectAndRadius(
      Rect.fromLTWH(labelX - 2, y - 1, tp.width + 4, labelH + 2),
      const Radius.circular(2),
    );
    canvas.drawRRect(bg, Paint()..color = fill.withValues(alpha: 0.9));
    tp.paint(canvas, Offset(labelX, y));
  }
  canvas.restore();
}

/// Pointer hover/drag scrub that keeps the HA iframe from stealing the gesture.
///
/// Uses raw pointer events (not pan recognizers) so iPad Safari and the Home
/// Assistant iframe keep the drag. A tap without a drag clears the inspect line.
class GraphScrubListener extends StatefulWidget {
  const GraphScrubListener({
    super.key,
    required this.plotLeft,
    required this.plotRightInset,
    required this.onScrubFrac,
    required this.onClear,
    required this.child,
    this.onPointerCount,
  });

  final double plotLeft;
  final double plotRightInset;
  final ValueChanged<double> onScrubFrac;
  final VoidCallback onClear;
  final Widget child;

  /// Two-finger pinches skip scrub so zoom can take the gesture.
  final ValueChanged<int>? onPointerCount;

  @override
  State<GraphScrubListener> createState() => _GraphScrubListenerState();
}

class _GraphScrubListenerState extends State<GraphScrubListener> {
  final _pointers = <int>{};
  Offset? _downAt;
  var _moved = false;

  double get _plotWidth {
    final box = context.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? 0;
    return math.max(1, width - widget.plotLeft - widget.plotRightInset);
  }

  void _scrubAt(Offset local) {
    final frac = GraphScrub.fracFromLocalX(
      x: local.dx,
      plotLeft: widget.plotLeft,
      plotWidth: _plotWidth,
    );
    if (frac == null) return;
    widget.onScrubFrac(frac);
  }

  void _down(PointerDownEvent e) {
    _pointers.add(e.pointer);
    widget.onPointerCount?.call(_pointers.length);
    if (_pointers.length != 1) return;
    _downAt = e.localPosition;
    _moved = false;
    _scrubAt(e.localPosition);
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.contains(e.pointer)) return;
    if (_pointers.length != 1) return;
    final start = _downAt;
    if (start != null && (e.localPosition - start).distance > 3) {
      _moved = true;
    }
    _scrubAt(e.localPosition);
  }

  void _hover(PointerHoverEvent e) {
    if (_pointers.isNotEmpty) return;
    _scrubAt(e.localPosition);
  }

  void _up(PointerEvent e) {
    final wasSingle = _pointers.length == 1 && _pointers.contains(e.pointer);
    _pointers.remove(e.pointer);
    widget.onPointerCount?.call(_pointers.length);
    if (wasSingle && !_moved && e is PointerUpEvent) {
      widget.onClear();
    }
    if (_pointers.isEmpty) {
      _downAt = null;
      _moved = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerHover: _hover,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: widget.child,
      ),
    );
  }
}
