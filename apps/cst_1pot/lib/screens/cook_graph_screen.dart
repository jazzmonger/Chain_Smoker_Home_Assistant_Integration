import '../widgets/time_axis.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../temp_history.dart';
import '../temp_units.dart';
import '../widgets/graph_pinch_zoom.dart';

/// Chamber, RTD error (chamber - SET), and auger ON/OFF times.
class CookGraphScreen extends StatefulWidget {
  const CookGraphScreen({
    super.key,
    required this.chamber,
    required this.firepot,
    required this.rtdError,
    required this.auger,
    required this.setpointF,
    this.unitsFahrenheit = true,
  });

  final TempHistory chamber;
  final TempHistory firepot;
  final TempHistory rtdError;
  final List<AugerSeg> auger;
  final double setpointF;
  final bool unitsFahrenheit;

  @override
  State<CookGraphScreen> createState() => _CookGraphScreenState();
}

class _CookGraphScreenState extends State<CookGraphScreen> {
  int _idx = 0;
  int _lagMs = 0;

  Duration get _zoomWindow => GraphTimeWindows.values[_idx];

  /// Zoom window, shrunk to the recorded history when that is shorter, so
  /// the oldest data starts at the LEFT edge and "now" is the RIGHT edge.
  Duration get _window {
    final w = _zoomWindow;
    if (_lagMs > 0) return w;
    DateTime? first = widget.chamber.firstAt;
    final fp = widget.firepot.firstAt;
    if (fp != null && (first == null || fp.isBefore(first))) first = fp;
    if (first == null) return w;
    final span = DateTime.now().difference(first);
    const minW = Duration(minutes: 1);
    if (span >= w) return w;
    return span < minW ? (w < minW ? w : minW) : span;
  }

  DateTime get _viewEnd =>
      DateTime.now().subtract(Duration(milliseconds: _lagMs));

  int get _maxLagMs {
    DateTime? earliest;
    void consider(DateTime? t) {
      if (t == null) return;
      if (earliest == null || t.isBefore(earliest!)) earliest = t;
    }

    consider(widget.chamber.firstAt);
    consider(widget.firepot.firstAt);
    consider(widget.rtdError.firstAt);
    for (final s in widget.auger) {
      consider(s.start);
    }
    if (earliest == null) return 0;
    final span =
        DateTime.now().difference(earliest!).inMilliseconds -
        _window.inMilliseconds;
    return span < 0 ? 0 : span;
  }

  void _clampLag() {
    _lagMs = _lagMs.clamp(0, _maxLagMs);
  }

  double _backDx = 0;

  void _maybePop(DragEndDetails d) {
    if (_backDx > 60 || (d.primaryVelocity ?? 0) > 300) {
      Navigator.of(context).maybePop();
    }
  }

  void _zoomIn() {
    setState(() {
      _idx = GraphTimeWindows.zoomIn(_idx);
      _clampLag();
    });
  }

  void _zoomOut() {
    setState(() {
      _idx = GraphTimeWindows.zoomOut(_idx);
      _clampLag();
    });
  }

  /// Zoomed = older history exists outside the view (something to pan).
  bool get _zoomed => _maxLagMs > 0;
  int _lagAtPanStart = 0;

  void _panStart() {
    _backDx = 0;
    _lagAtPanStart = _lagMs;
  }

  /// Left-to-right over the charts goes back: any clear swipe when not
  /// zoomed; only a fast flick (> 800 px/s) when zoomed (slower = pan).
  void _panEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final back = _zoomed ? v > 800 : (_backDx > 60 || v > 300);
    if (!back) return;
    setState(() => _lagMs = _lagAtPanStart);
    Navigator.of(context).maybePop();
  }

  void _panDx(double dx) {
    _backDx += dx;
    final width = MediaQuery.sizeOf(context).width - 80;
    if (width < 8) return;
    setState(() {
      _lagMs = (_lagMs + dx / width * _window.inMilliseconds).round();
      _clampLag();
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = _window.inMinutes;
    return Scaffold(
      backgroundColor: CookTheme.bgTop,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: CookTheme.pageGradient),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => _backDx = 0,
                onHorizontalDragUpdate: (d) => _backDx += d.delta.dx,
                onHorizontalDragEnd: _maybePop,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: Icon(
                          Icons.chevron_left,
                          color: CookTheme.neon,
                        ),
                      ),
                      const Text(
                        'Graph',
                        style: TextStyle(
                          color: CookTheme.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${m}m',
                        style: TextStyle(
                          color: CookTheme.muted,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final plotH = (constraints.maxHeight * 0.55).clamp(
                      240.0,
                      340.0,
                    );
                    const augerH = 164.0;
                    return Stack(
                      children: [
                        Positioned.fill(
                          child: PinchZoomListener(
                            onZoomIn: _zoomIn,
                            onZoomOut: _zoomOut,
                            onPanDx: _panDx,
                            onPanStart: _panStart,
                            onPanEnd: _panEnd,
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(8, 0, 40, 24),
                              child: Column(
                                children: [
                                  SizedBox(
                                    height: plotH,
                                    child: _ChamberComboPlot(
                                      chamber: widget.chamber,
                                      firepot: widget.firepot,
                                      setpointF: widget.setpointF,
                                      unitsFahrenheit: widget.unitsFahrenheit,
                                      window: _window,
                                      viewEnd: _viewEnd,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    height: plotH,
                                    child: _LabeledPlot(
                                      title: 'RTD error',
                                      value: _fmtDelta(
                                        widget.rtdError.lastFAtOrBefore(
                                          _viewEnd,
                                        ),
                                      ),
                                      valueColor: const Color(0xFF22D3EE),
                                      child: CustomPaint(
                                        painter: _SeriesPainter(
                                          history: widget.rtdError,
                                          window: _window,
                                          viewEnd: _viewEnd,
                                          color: const Color(0xFF22D3EE),
                                          unitsFahrenheit: widget.unitsFahrenheit,
                                          floor: -80,
                                          includeZero: true,
                                          emptyMin: -15,
                                          emptyMax: 15,
                                          zeroLine: true,
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  SizedBox(
                                    height: augerH,
                                    child: _LabeledPlot(
                                      title: 'Auger ON / OFF',
                                      value: _augerValue(
                                        widget.auger,
                                        _viewEnd,
                                      ),
                                      valueColor:
                                          _augerOnAt(widget.auger, _viewEnd)
                                          ? const Color(0xFFEF4444)
                                          : const Color(0xFFD4D4D8),
                                      child: CustomPaint(
                                        painter: _AugerPainter(
                                          segs: widget.auger,
                                          window: _window,
                                          viewEnd: _viewEnd,
                                        ),
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Left-edge strip: swipe left-to-right goes back
                        // (one-finger pans inside the charts still pan).
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: 60,
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onHorizontalDragStart: (_) => _backDx = 0,
                            onHorizontalDragUpdate: (d) =>
                                _backDx += d.delta.dx,
                            onHorizontalDragEnd: _maybePop,
                          ),
                        ),
                      ],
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

  String _fmtDelta(double? f) {
    if (f == null || !f.isFinite) return '--';
    return TempUnits.formatDelta(f, widget.unitsFahrenheit);
  }

  static String _augerValue(List<AugerSeg> segs, DateTime at) {
    final s = _augerSegAt(segs, at);
    if (s == null) return '--';
    final end = s.end ?? DateTime.now();
    final secs = end.difference(s.start).inSeconds.clamp(0, 9999);
    return '${s.on ? 'ON' : 'OFF'} ${secs}s';
  }

  static bool _augerOnAt(List<AugerSeg> segs, DateTime at) {
    return _augerSegAt(segs, at)?.on ?? false;
  }

  static AugerSeg? _augerSegAt(List<AugerSeg> segs, DateTime at) {
    for (var i = segs.length - 1; i >= 0; i--) {
      final s = segs[i];
      final end = s.end ?? DateTime.now();
      if (!at.isBefore(s.start) && !at.isAfter(end)) return s;
    }
    return null;
  }
}

class _ChamberComboPlot extends StatelessWidget {
  const _ChamberComboPlot({
    required this.chamber,
    required this.firepot,
    required this.setpointF,
    required this.unitsFahrenheit,
    required this.window,
    required this.viewEnd,
  });

  final TempHistory chamber;
  final TempHistory firepot;
  final double setpointF;
  final bool unitsFahrenheit;
  final Duration window;
  final DateTime viewEnd;

  static Color get _chamber => CookTheme.chamberYellow;
  static const _set = Color(0xFFFAFAFA);
  static const _firepot = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context) {
    final chF = chamber.lastFAtOrBefore(viewEnd);
    final fpF = firepot.lastFAtOrBefore(viewEnd);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: CookTheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1A2830)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Chamber',
                  style: TextStyle(
                    color: CookTheme.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
              ],
            ),
            const SizedBox(height: 2),
            Wrap(
              spacing: 12,
              runSpacing: 2,
              children: [
                Text(
                  chF == null
                      ? '--'
                      : TempUnits.format(chF, unitsFahrenheit),
                  style: TextStyle(
                    color: _chamber,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  TempUnits.format(setpointF, unitsFahrenheit),
                  style: const TextStyle(
                    color: _set,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  fpF == null
                      ? 'FirePot --'
                      : 'FirePot ${TempUnits.format(fpF, unitsFahrenheit)}',
                  style: const TextStyle(
                    color: _firepot,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _VertLegend(label: 'Chamber', color: _chamber),
                  Expanded(
                    child: CustomPaint(
                      painter: _SeriesPainter(
                        history: chamber,
                        firepot: firepot,
                        window: window,
                        viewEnd: viewEnd,
                        color: _chamber,
                        unitsFahrenheit: unitsFahrenheit,
                        setpointF: setpointF,
                        floor: 0,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  const _VertLegend(label: 'FirePot', color: _firepot),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VertLegend extends StatelessWidget {
  const _VertLegend({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 18,
      child: Center(
        child: RotatedBox(
          quarterTurns: 3,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.visible,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              height: 1.0,
            ),
          ),
        ),
      ),
    );
  }
}

class _LabeledPlot extends StatelessWidget {
  const _LabeledPlot({
    required this.title,
    required this.child,
    this.value,
    this.valueColor,
  });

  final String title;
  final String? value;
  final Color? valueColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: CookTheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1A2830)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (value != null) ...[
              const SizedBox(height: 2),
              Text(
                value!,
                style: TextStyle(
                  color: valueColor ?? CookTheme.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 4),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _SeriesPainter extends CustomPainter {
  _SeriesPainter({
    required this.history,
    required this.window,
    required this.viewEnd,
    required this.color,
    required this.unitsFahrenheit,
    this.firepot,
    this.setpointF,
    this.floor = 0,
    this.includeZero = false,
    this.emptyMin = 150,
    this.emptyMax = 300,
    this.zeroLine = false,
  });

  final TempHistory history;
  final TempHistory? firepot;
  final Duration window;
  final DateTime viewEnd;
  final Color color;
  final bool unitsFahrenheit;
  final double? setpointF;
  final double floor;
  final bool includeZero;
  final double emptyMin;
  final double emptyMax;
  final bool zeroLine;

  static const _grid = Color(0xFF2A2F38);
  static const _label = Color(0xFF9CA3AF);
  static const _set = Color(0xFFFAFAFA);

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const bottomPad = 26.0;
    const topPad = 10.0;
    final fp = firepot;
    final dual = fp != null && fp.samples.isNotEmpty;
    final rightPad = dual ? 34.0 : 0.0;
    final plot = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(8, size.width - leftPad - rightPad),
      math.max(8, size.height - topPad - bottomPad),
    );
    var chRange = history.yRangeForWindow(
      window,
      end: viewEnd,
      floor: floor,
      emptyMin: emptyMin,
      emptyMax: emptyMax,
      includeZero: includeZero,
    );
    if (setpointF != null && setpointF!.isFinite) {
      var lo = math.min(chRange.min, setpointF!);
      var hi = math.max(chRange.max, setpointF!);
      if (hi <= lo) hi = lo + 10;
      chRange = (min: lo, max: hi);
    }
    final fpRange = dual
        ? fp.yRangeForWindow(
            window,
            end: viewEnd,
            floor: floor,
            emptyMin: 200,
            emptyMax: 400,
          )
        : chRange;
    final yMin = chRange.min;
    final yMax = chRange.max;
    final now = DateTime.now();
    final cutoff = viewEnd.subtract(window);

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
        text: TempUnits.displayFromF(v, unitsFahrenheit).round().toString(),
        style: TextStyle(color: dual ? color : _label, fontSize: 9, height: 1),
      );
      tp.layout();
      tp.paint(canvas, Offset(2, y - tp.height / 2));
      if (dual) {
        final fv = fpRange.min + (fpRange.max - fpRange.min) * t;
        tp.text = TextSpan(
          text: TempUnits.displayFromF(fv, unitsFahrenheit).round().toString(),
          style: const TextStyle(
            color: Color(0xFFEF4444),
            fontSize: 9,
            height: 1,
          ),
        );
        tp.layout();
        tp.paint(canvas, Offset(plot.right + 4, y - tp.height / 2));
      }
    }

    for (final tick in timeTicks(window, now.difference(viewEnd))) {
      final x = plot.right - tick.fromRight * plot.width;
      tp.text = TextSpan(
        text: tick.label,
        style: const TextStyle(color: _label, fontSize: 9, height: 1),
      );
      tp.layout();
      tp.paint(
        canvas,
        Offset(
          (x - tp.width / 2).clamp(plot.left - 6, size.width - tp.width),
          plot.bottom + 3,
        ),
      );
    }

    tp.text = const TextSpan(
      text: 'Time',
      style: TextStyle(color: _label, fontSize: 9, fontWeight: FontWeight.w600),
    );
    tp.layout();
    tp.paint(
      canvas,
      Offset(plot.left + plot.width / 2 - tp.width / 2, size.height - 11),
    );

    if (zeroLine && yMin < 0 && yMax > 0) {
      final ty = (0 - yMin) / (yMax - yMin);
      final y = plot.bottom - ty * plot.height;
      _dash(canvas, Offset(plot.left, y), Offset(plot.right, y), _set);
    }

    if (setpointF != null && setpointF!.isFinite) {
      final ty = ((setpointF! - yMin) / (yMax - yMin)).clamp(0.0, 1.0);
      final y = plot.bottom - ty * plot.height;
      _dash(canvas, Offset(plot.left, y), Offset(plot.right, y), _set);
    }

    if (fp != null && dual) {
      _strokeSeries(
        canvas,
        plot,
        fp,
        cutoff,
        viewEnd,
        window,
        fpRange.min,
        fpRange.max,
        const Color(0xFFEF4444),
      );
    }
    _strokeSeries(
      canvas,
      plot,
      history,
      cutoff,
      viewEnd,
      window,
      yMin,
      yMax,
      color,
    );
  }

  void _strokeSeries(
    Canvas canvas,
    Rect plot,
    TempHistory hist,
    DateTime cutoff,
    DateTime viewEnd,
    Duration window,
    double yMin,
    double yMax,
    Color color,
  ) {
    final pts = <Offset>[];
    for (final s in hist.samples) {
      if (s.at.isBefore(cutoff) || s.at.isAfter(viewEnd)) continue;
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
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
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
    if (len == 0) return;
    final ux = dx / len;
    final uy = dy / len;
    var dist = 0.0;
    while (dist < len) {
      final end = math.min(dist + dash, len);
      canvas.drawLine(
        Offset(a.dx + ux * dist, a.dy + uy * dist),
        Offset(a.dx + ux * end, a.dy + uy * end),
        paint,
      );
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _SeriesPainter old) =>
      old.history != history ||
      old.firepot != firepot ||
      old.window != window ||
      old.viewEnd != viewEnd ||
      old.setpointF != setpointF ||
      old.color != color;
}

class _AugerPainter extends CustomPainter {
  _AugerPainter({
    required this.segs,
    required this.window,
    required this.viewEnd,
  });

  final List<AugerSeg> segs;
  final Duration window;
  final DateTime viewEnd;

  static const _on = Color(0xFFEF4444);
  static const _off = Color(0xFFD4D4D8);
  static const _label = Color(0xFF9CA3AF);

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 34.0;
    const bottomPad = 18.0;
    const topPad = 4.0;
    final plot = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(8, size.width - leftPad),
      math.max(8, size.height - topPad - bottomPad),
    );
    final now = DateTime.now();
    final cutoff = viewEnd.subtract(window);
    final spanMs = window.inMilliseconds.toDouble();

    canvas.drawRect(plot, Paint()..color = const Color(0xFF12161A));

    final tp = TextPainter(textDirection: TextDirection.ltr);
    tp.text = const TextSpan(
      text: 'Auger',
      style: TextStyle(color: _label, fontSize: 9, fontWeight: FontWeight.w600),
    );
    tp.layout();
    tp.paint(canvas, Offset(2, plot.center.dy - tp.height / 2));

    for (final seg in segs) {
      final end = seg.end ?? now;
      if (end.isBefore(cutoff) || seg.start.isAfter(viewEnd)) continue;
      final start = seg.start.isBefore(cutoff) ? cutoff : seg.start;
      final visEnd = end.isAfter(viewEnd) ? viewEnd : end;
      if (!start.isBefore(visEnd) && start != visEnd) continue;
      final x0 =
          plot.left +
          (start.difference(cutoff).inMilliseconds / spanMs).clamp(0, 1) *
              plot.width;
      final x1 =
          plot.left +
          (visEnd.difference(cutoff).inMilliseconds / spanMs).clamp(0, 1) *
              plot.width;
      final w = math.max(1.0, x1 - x0);
      final r = Rect.fromLTWH(x0, plot.top + 2, w, plot.height - 4);
      canvas.drawRect(r, Paint()..color = seg.on ? _on : _off);
      final secs = visEnd.difference(start).inSeconds;
      if (w >= 26 && secs >= 1) {
        tp.text = TextSpan(
          text: '${secs}s',
          style: TextStyle(
            color: seg.on ? const Color(0xFFFAFAFA) : const Color(0xFF18181B),
            fontSize: 9,
            fontWeight: FontWeight.w700,
          ),
        );
        tp.layout();
        if (tp.width + 4 < w) {
          tp.paint(
            canvas,
            Offset(x0 + (w - tp.width) / 2, plot.center.dy - tp.height / 2),
          );
        }
      }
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
  }

  @override
  bool shouldRepaint(covariant _AugerPainter old) =>
      old.segs != segs ||
      old.window != window ||
      old.viewEnd != viewEnd ||
      old.segs.length != segs.length;
}
