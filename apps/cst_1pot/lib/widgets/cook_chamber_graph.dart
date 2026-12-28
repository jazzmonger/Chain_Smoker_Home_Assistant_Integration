import 'dart:async';
import 'dart:math' as math;

import 'time_axis.dart';

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../temp_history.dart';
import '../temp_units.dart';
import 'graph_scrub.dart';
import 'set_temp_wheel.dart';

/// Home chamber plot: thin yellow line, auto-scaling time (X) and
/// temperature (Y) labels, pinch to zoom the time axis (5 min .. 120 min),
/// one-finger drag to pan back in time while zoomed. Optional tap callback.
/// Title row typography shared with [CookChamberGraph] header ("Chamber 60s").
class CookChamberGraphTitleStyle {
  CookChamberGraphTitleStyle._();

  static TextStyle text({required Color color}) => TextStyle(
        color: color,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      );
}

String formatRunHms(int seconds) {
  var s = seconds;
  if (s < 0) s = 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  final hs = h < 100 ? h.toString().padLeft(2, '0') : '$h';
  return '$hs:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}

/// "Running Time HH:MM:SS" under the set-temperature row while a cook is on.
/// [baseSeconds] is the controller's last report. The label keeps counting
/// between those reports.
class CookRunningTime extends StatefulWidget {
  const CookRunningTime({super.key, required this.baseSeconds});

  final int baseSeconds;

  @override
  State<CookRunningTime> createState() => _CookRunningTimeState();
}

class _CookRunningTimeState extends State<CookRunningTime> {
  late int _base;
  late DateTime _anchor;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _base = widget.baseSeconds;
    _anchor = DateTime.now();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(CookRunningTime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.baseSeconds != oldWidget.baseSeconds) {
      _base = widget.baseSeconds;
      _anchor = DateTime.now();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final extra = DateTime.now().difference(_anchor).inSeconds;
    final shown = _base + (extra < 0 ? 0 : extra);
    return Text(
      'Running Time ${formatRunHms(shown)}',
      textAlign: TextAlign.center,
      style: CookChamberGraphTitleStyle.text(color: CookTheme.muted),
    );
  }
}

class CookChamberGraph extends StatefulWidget {
  const CookChamberGraph({
    super.key,
    required this.history,
    required this.window,
    this.onTap,
    this.setpointF,
    this.unitsFahrenheit = true,
    this.onZoomIn,
    this.onZoomOut,
    this.titlePrefix = 'Chamber',
    this.extraSeries = const [],
    this.windowLimit,
    this.elapsedOrigin,
    this.fitFullHistoryOnDoubleTap = false,
    this.titleRowOffsetY = -3,
  });

  final TempHistory history;
  final double? setpointF;
  final bool unitsFahrenheit;
  final String titlePrefix;
  final List<({TempHistory history, Color color, String label})> extraSeries;

  /// Upper pinch limit. Home live cooks stay at [maxWindow]. Demo uses 18 h.
  final Duration? windowLimit;

  /// When set, X labels are hours from this instant (0h at the left of a full cook).
  final DateTime? elapsedOrigin;

  /// Initial visible window (clamped to [minWindow]..[windowLimit]).
  final Duration window;
  final VoidCallback? onTap;

  /// Double-tap expands the time axis to all samples in [history] (and extras).
  final bool fitFullHistoryOnDoubleTap;

  /// Vertical nudge for the title row (Chamber 60m, SET, live temp).
  final double titleRowOffsetY;

  /// Legacy step-zoom callbacks (no longer needed; zoom is continuous).
  final VoidCallback? onZoomIn;
  final VoidCallback? onZoomOut;

  static const minWindow = Duration(minutes: 5);
  static const maxWindow = Duration(minutes: 120);

  @override
  State<CookChamberGraph> createState() => _CookChamberGraphState();
}

class _CookChamberGraphState extends State<CookChamberGraph> {
  late double _windowSec;
  double _panSec = 0; // how far the view end sits before "now"
  double _startWindowSec = 0;
  double _plotWidth = 1;
  double? _scrubFrac;
  int _pointerCount = 0;

  static final double _minSec = CookChamberGraph.minWindow.inSeconds.toDouble();

  double get _maxSec =>
      (widget.windowLimit ?? CookChamberGraph.maxWindow).inSeconds.toDouble();

  @override
  void initState() {
    super.initState();
    _applyWindow();
  }

  @override
  void didUpdateWidget(covariant CookChamberGraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.window != widget.window ||
        oldWidget.windowLimit != widget.windowLimit) {
      _applyWindow();
      _panSec = 0;
      _scrubFrac = null;
    }
  }

  void _applyWindow() {
    _windowSec = widget.window.inSeconds.toDouble().clamp(_minSec, _maxSec);
  }

  double get _maxPanSec => math.max(0, _maxSec - _windowSec);

  void _onScaleStart(ScaleStartDetails d) => _startWindowSec = _windowSec;

  void _onScaleUpdate(ScaleUpdateDetails d) {
    setState(() {
      if (d.pointerCount >= 2) {
        final s = d.horizontalScale.isFinite && d.horizontalScale > 0
            ? d.horizontalScale
            : d.scale;
        _windowSec = (_startWindowSec / s).clamp(_minSec, _maxSec);
        // Two-finger drag still pans the zoomed window.
        _panSec += d.focalPointDelta.dx / _plotWidth * _windowSec;
      }
      // One-finger inspect is handled by [GraphScrubListener] on the plot,
      // whose local coordinates match the painted axes.
      _panSec = _panSec.clamp(0, _maxPanSec);
    });
  }

  String? _scrubSemantics() {
    final frac = _scrubFrac;
    if (frac == null) return null;
    final end = DateTime.now().subtract(Duration(seconds: _panSec.round()));
    final window = _visibleWindow();
    final start = end.subtract(window);
    final inspectTime = GraphScrub.inspectTime(
      axisOrigin: start,
      window: window,
      scrubFrac: frac,
      newest: null,
    );
    final tags = <String>[];
    final chamber = widget.history.valueAtTime(inspectTime);
    if (chamber != null) {
      tags.add(
        GraphScrub.valueTag(
          widget.titlePrefix,
          TempUnits.format(
            chamber,
            widget.unitsFahrenheit,
            includeUnit: true,
          ),
        ),
      );
    }
    final setF = widget.setpointF;
    if (setF != null && setF.isFinite) {
      tags.add(
        GraphScrub.valueTag(
          'Set',
          TempUnits.format(setF, widget.unitsFahrenheit, includeUnit: true),
        ),
      );
    }
    for (final series in widget.extraSeries) {
      final v = series.history.valueAtTime(inspectTime);
      if (v == null) continue;
      tags.add(
        GraphScrub.valueTag(
          series.label.isEmpty ? 'Probe' : series.label,
          TempUnits.format(v, widget.unitsFahrenheit, includeUnit: true),
        ),
      );
    }
    return 'Scrub crosshair ${GraphScrub.formatInspectTime(inspectTime)} ${tags.join(' ')}';
  }

  void _fitFullKnownHistory() {
    DateTime? first = widget.history.firstAt;
    for (final series in widget.extraSeries) {
      final t = series.history.firstAt;
      if (t != null && (first == null || t.isBefore(first))) {
        first = t;
      }
    }
    if (first == null) {
      _panSec = 0;
      _applyWindow();
      return;
    }
    final spanSec = DateTime.now().difference(first).inSeconds.toDouble();
    _windowSec = math.max(_minSec, spanSec);
    _panSec = 0;
  }

  /// Same fit as [CookGraphScreen]: shrink the window to recorded history so
  /// the trace spans left (oldest) to right (now).
  Duration _visibleWindow() {
    final nominal = Duration(
      seconds: _windowSec.round().clamp(_minSec.round(), _maxSec.round()),
    );
    if (_panSec > 0) return nominal;
    final first = widget.history.firstAt;
    if (first == null) return nominal;
    final span = DateTime.now().difference(first);
    const minW = Duration(minutes: 1);
    if (span >= nominal) return nominal;
    if (span < minW) return nominal < minW ? nominal : minW;
    return span;
  }

  String get _label {
    final w = _visibleWindow();
    final sec = w.inSeconds;
    final back = (_panSec / 60).round();
    if (sec < 120) {
      final label = '${widget.titlePrefix} ${sec}s';
      return back > 0 ? '$label  (-${back}m)' : label;
    }
    if (sec >= 3600) {
      final h = (sec / 3600).round();
      final label = '${widget.titlePrefix} ${h}h';
      return back > 0 ? '$label  (-${back}m)' : label;
    }
    final m = (sec / 60).round();
    return back > 0 ? '${widget.titlePrefix} ${m}m  (-${back}m)' : '${widget.titlePrefix} ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final history = widget.history;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() => _scrubFrac = null);
        widget.onTap?.call();
      },
      onDoubleTap: widget.fitFullHistoryOnDoubleTap
          ? () => setState(_fitFullKnownHistory)
          : null,
      onScaleStart: _onScaleStart,
      onScaleUpdate: _onScaleUpdate,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: CookTheme.card,
          borderRadius: BorderRadius.circular(14),
          border: CookTheme.graphCardBorder,
          boxShadow: CookTheme.cardShadow,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Transform.translate(
                offset: Offset(0, widget.titleRowOffsetY),
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Row(
                    children: [
                      Text(
                        _label,
                        style: CookChamberGraphTitleStyle.text(
                          color: CookTheme.muted,
                        ),
                      ),
                      for (final series in widget.extraSeries)
                        if (series.label.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            width: 12,
                            height: 2,
                            color: series.color,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            series.label,
                            style: TextStyle(
                              color: series.color,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                    const Spacer(),
                    Text(
                      widget.setpointF != null && widget.setpointF!.isFinite
                          ? TempUnits.format(widget.setpointF!, widget.unitsFahrenheit, includeUnit: false)
                          : '',
                      style: TextStyle(
                        color: _CookGraphPainter.setLine,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (widget.setpointF != null && widget.setpointF!.isFinite)
                      const SizedBox(width: 8),
                    Text(
                      history.lastF == null
                          ? '--'
                          : TempUnits.format(
                              history.lastF!,
                              widget.unitsFahrenheit,
                            ),
                      style: TextStyle(
                        color: _CookGraphPainter.line,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    _plotWidth = math.max(
                      1,
                      c.maxWidth - _CookGraphPainter.leftAxis,
                    );
                    return Semantics(
                      label: _scrubSemantics() ?? 'Control temperature graph',
                      child: GraphScrubListener(
                        plotLeft: _CookGraphPainter.leftAxis,
                        plotRightInset: 0,
                        onPointerCount: (n) => _pointerCount = n,
                        onScrubFrac: (frac) {
                          if (_pointerCount >= 2) return;
                          setState(() => _scrubFrac = frac);
                        },
                        onClear: () => setState(() => _scrubFrac = null),
                        child: CustomPaint(
                          painter: _CookGraphPainter(
                            history: history,
                            extraSeries: widget.extraSeries,
                            setpointF: widget.setpointF,
                            unitsFahrenheit: widget.unitsFahrenheit,
                            window: _visibleWindow(),
                            elapsedOrigin: widget.elapsedOrigin,
                            end: DateTime.now().subtract(
                              Duration(seconds: _panSec.round()),
                            ),
                            scaler: MediaQuery.textScalerOf(context),
                            sampleCount: history.samples.length,
                            titlePrefix: widget.titlePrefix,
                            scrubFrac: _scrubFrac,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CookGraphPainter extends CustomPainter {
  _CookGraphPainter({
    required this.history,
    required this.extraSeries,
    required this.setpointF,
    required this.elapsedOrigin,
    required this.unitsFahrenheit,
    required this.window,
    required this.end,
    required this.scaler,
    required this.sampleCount,
    required this.titlePrefix,
    required this.scrubFrac,
  });

  final TempHistory history;
  final List<({TempHistory history, Color color, String label})> extraSeries;
  final double? setpointF;
  final DateTime? elapsedOrigin;
  final bool unitsFahrenheit;
  final Duration window;
  final DateTime end;
  final TextScaler scaler;
  final int sampleCount;
  final String titlePrefix;
  final double? scrubFrac;

  static Color get line => CookTheme.chamberYellow;
  static Color get setLine => CookTheme.graphSetLine;
  static const leftAxis = 30.0;
  static const bottomAxis = 20.0;
  static TextStyle get _labelStyle => TextStyle(
    color: CookTheme.muted,
    fontSize: 9,
    fontWeight: FontWeight.w600,
    height: 1.0,
  );

  /// "Nice" step (1/2/5 x 10^n) giving about [target] divisions.
  static double _niceStep(double range, int target) {
    final raw = range / target;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    for (final m in const [1.0, 2.0, 5.0, 10.0]) {
      if (raw <= m * mag) return m * mag;
    }
    return 10 * mag;
  }

  void _text(
    Canvas canvas,
    Size size,
    Rect plot,
    String s,
    Offset at, {
    bool right = false,
    bool center = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: _labelStyle),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    var o = at;
    if (right) {
      // Y label: keep inside the plot's vertical extent. A plot shorter
      // than the label has no legal range; skip it instead of throwing.
      final lo = plot.top + tp.height / 2;
      final hi = plot.bottom - tp.height / 2;
      if (hi < lo) return;
      final cy = at.dy.clamp(lo, hi);
      o = Offset(at.dx - tp.width, cy - tp.height / 2);
    }
    if (center) {
      // X label: keep inside the card horizontally.
      final maxX = size.width - tp.width;
      if (maxX < 0) return;
      final x = (at.dx - tp.width / 2).clamp(0.0, maxX);
      o = Offset(x, at.dy);
    }
    tp.paint(canvas, o);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(
      leftAxis,
      0,
      size.width,
      size.height - bottomAxis,
    );
    if (plot.width <= 0 || plot.height <= 0) return;
    canvas.drawRect(plot, Paint()..color = CookTheme.graphPlotFill);
    final grid = Paint()
      ..color = CookTheme.graphGrid
      ..strokeWidth = 1;

    var range = history.yRangeForWindow(window, end: end, floor: 0);
    for (final series in extraSeries) {
      final r = series.history.yRangeForWindow(window, end: end, floor: 0);
      range = (
        min: math.min(range.min, r.min),
        max: math.max(range.max, r.max),
      );
    }
    if (setpointF != null && setpointF!.isFinite) {
      var lo = math.min(range.min, setpointF!);
      var hi = math.max(range.max, setpointF!);
      if (hi <= lo) hi = lo + 10;
      range = (min: lo, max: hi);
    }
    var step = _niceStep(range.max - range.min, 4);
    var yMin = (range.min / step).floor() * step;
    var yMax = (range.max / step).ceil() * step;
    // Rounding the top tick up was painting 500 when the setpoint cap is 450.
    const cap = SetTempWheel.maxF;
    if (range.max <= cap && yMax > cap) {
      yMax = cap;
      if (yMin >= yMax) yMin = yMax - 150;
      step = (yMax - yMin) / 3;
      if (step < 1) step = 1;
    }
    double yOf(double f) =>
        plot.bottom - (f - yMin) / (yMax - yMin) * plot.height;
    for (var v = yMin; v <= yMax + 1e-6; v += step) {
      final y = yOf(v);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      _text(
        canvas,
        size,
        plot,
        '${TempUnits.displayFromF(v, unitsFahrenheit).round()}',
        Offset(plot.left - 4, y),
        right: true,
      );
    }
    // X axis: minutes before the view end, ~4-6 labels.
    final start = end.subtract(window);
    double xOf(DateTime t) =>
        plot.left +
        t.difference(start).inMilliseconds / window.inMilliseconds * plot.width;
    for (final t in timeTicks(
      window,
      DateTime.now().difference(end),
      elapsedOrigin: elapsedOrigin,
      viewEnd: end,
    )) {
      final x = plot.right - t.fromRight * plot.width;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), grid);
      _text(
        canvas,
        size,
        plot,
        t.label,
        Offset(x, plot.bottom + 3),
        center: true,
      );
    }

    if (setpointF != null && setpointF!.isFinite) {
      final y = yOf(setpointF!).clamp(plot.top, plot.bottom);
      _dash(
        canvas,
        Offset(plot.left, y),
        Offset(plot.right, y),
        setLine,
      );
    }

    final linePaint = Paint()
      ..color = line
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    void drawHistory(TempHistory h, Paint paint) {
      paint
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true;
      final pts = <Offset>[];
      for (final s in h.samples) {
        if (s.at.isBefore(start) || s.at.isAfter(end)) continue;
        final x = xOf(s.at);
        final y = yOf(s.f);
        if (!x.isFinite || !y.isFinite) continue;
        pts.add(Offset(x, y.clamp(plot.top, plot.bottom)));
      }
      if (pts.isEmpty) {
        final f = h.lastF;
        if (f != null && f.isFinite) {
          final y = yOf(f);
          if (y.isFinite) {
            pts.add(Offset(plot.right, y.clamp(plot.top, plot.bottom)));
          }
        }
      }
      pts.sort((a, b) => a.dx.compareTo(b.dx));
      canvas.save();
      canvas.clipRect(plot);
      if (pts.length == 1) {
        canvas.drawCircle(
          pts.first,
          1,
          Paint()
            ..color = paint.color
            ..style = PaintingStyle.fill
            ..isAntiAlias = true,
        );
      } else if (pts.length >= 2) {
        canvas.drawPath(_smoothThrough(pts), paint);
      }
      canvas.restore();
    }

    drawHistory(history, linePaint);
    for (final series in extraSeries) {
      drawHistory(series.history, Paint()..color = series.color);
    }

    DateTime? newest;
    void consider(TempHistory h) {
      for (final s in h.samples) {
        if (s.at.isBefore(start) || s.at.isAfter(end)) continue;
        if (newest == null || s.at.isAfter(newest!)) newest = s.at;
      }
    }

    consider(history);
    for (final series in extraSeries) {
      consider(series.history);
    }
    final newestFromLeft = newest == null
        ? null
        : ((xOf(newest!) - plot.left) / math.max(plot.width, 1)).clamp(0.0, 1.0);
    final scrubX = GraphScrub.scrubX(
      plot: plot,
      scrubFrac: scrubFrac,
      newestFromLeft: newestFromLeft,
    );
    final inspectTime = GraphScrub.inspectTime(
      axisOrigin: start,
      window: window,
      scrubFrac: scrubFrac,
      newest: newest,
    );
    final hits = <GraphScrubHit>[];
    void addHit(String label, Color color, double? v) {
      if (v == null || !v.isFinite) return;
      hits.add(
        GraphScrubHit(
          color: color,
          tempF: v,
          anchorY: yOf(v).clamp(plot.top, plot.bottom),
          text: GraphScrub.valueTag(
            label,
            TempUnits.format(v, unitsFahrenheit, includeUnit: true),
          ),
        ),
      );
    }

    addHit(titlePrefix, line, history.valueAtTime(inspectTime));
    if (setpointF != null && setpointF!.isFinite) {
      addHit('Set', setLine, setpointF);
    }
    for (final series in extraSeries) {
      addHit(
        series.label.isEmpty ? 'Probe' : series.label,
        series.color,
        series.history.valueAtTime(inspectTime),
      );
    }
    paintGraphScrubOverlay(
      canvas: canvas,
      plot: plot,
      scrubX: scrubX,
      active: scrubFrac != null,
      inspectTime: inspectTime,
      hits: hits,
      scaler: scaler,
      timeStyle: _labelStyle.copyWith(color: CookTheme.fg, fontSize: 8),
      labelFill: CookTheme.graphPlotFill,
    );
  }

  /// Catmull-Rom curve through every sample. The stroke is the graph.
  Path _smoothThrough(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts[1].dx, pts[1].dy);
      return path;
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i == 0 ? pts[i] : pts[i - 1];
      final p1 = pts[i];
      final p2 = pts[i + 1];
      final p3 = i + 2 < pts.length ? pts[i + 2] : p2;
      final c1 = Offset(
        p1.dx + (p2.dx - p0.dx) / 6,
        p1.dy + (p2.dy - p0.dy) / 6,
      );
      final c2 = Offset(
        p2.dx - (p3.dx - p1.dx) / 6,
        p2.dy - (p3.dy - p1.dy) / 6,
      );
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
    }
    return path;
  }

  void _dash(Canvas canvas, Offset a, Offset b, Color color) {
    const dash = 6.0;
    const gap = 4.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1) return;
    final ux = dx / len;
    final uy = dy / len;
    var dist = 0.0;
    while (dist < len) {
      final seg = math.min(dash, len - dist);
      final x0 = a.dx + ux * dist;
      final y0 = a.dy + uy * dist;
      final x1 = a.dx + ux * (dist + seg);
      final y1 = a.dy + uy * (dist + seg);
      canvas.drawLine(Offset(x0, y0), Offset(x1, y1), paint);
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _CookGraphPainter old) => true;
}
