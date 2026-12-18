import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../all_temps_time_windows.dart';
import '../cook_theme.dart';
import '../temp_history.dart';
import '../temp_units.dart';
import '../widgets/time_axis.dart';

/// Multi-series All Temps plot with labeled axes, pinch zoom, scrub, and pan.
class AllTempsMultiGraph extends StatefulWidget {
  const AllTempsMultiGraph({
    super.key,
    required this.series,
    required this.window,
    required this.unitsFahrenheit,
    this.setpointF,
    this.elapsedOrigin,
    this.plotTitle,
    this.plotTitleRight,
    this.plotTitleColor,
    this.plotTitleRightColor,
    this.showValueTags = true,
    this.doorEvents = const [],
  });

  final List<AllTempsGraphSeries> series;
  final Duration window;
  final bool unitsFahrenheit;
  final double? setpointF;
  final String? plotTitle;
  final String? plotTitleRight;
  final Color? plotTitleColor;
  final Color? plotTitleRightColor;

  /// Hours from the start of a finished cook, instead of "ago" labels.
  final DateTime? elapsedOrigin;

  /// Live temperature tags on the plot. Off when another page covers Temps.
  final bool showValueTags;

  /// Door-open times. A blue vertical DOOR pill sits above the chamber plot.
  final List<DateTime> doorEvents;

  @override
  State<AllTempsMultiGraph> createState() => _AllTempsMultiGraphState();
}

class AllTempsGraphSeries {
  AllTempsGraphSeries({
    required this.id,
    required this.label,
    required this.color,
    required this.history,
    this.enabled = true,
    this.dashed = false,
    this.rightAxis = false,
  });

  final String id;
  final String label;
  final Color color;
  final TempHistory history;
  final bool enabled;
  final bool dashed;

  /// Fire pot on the All view uses the right scale so it does not squash the probes.
  final bool rightAxis;
}

/// Time preset chips — sits just above the shell tab bar.
class AllTempsWindowChipsRow extends StatelessWidget {
  const AllTempsWindowChipsRow({
    super.key,
    required this.selectedWindow,
    required this.onPresetTap,
    this.extraLabel,
    this.extraWindow,
    this.onExtraTap,
  });

  final Duration selectedWindow;
  final ValueChanged<int> onPresetTap;

  /// Demo cook adds one longer chip (18 h) without changing the live presets.
  final String? extraLabel;
  final Duration? extraWindow;
  final VoidCallback? onExtraTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            for (var i = 0; i < AllTempsTimeWindows.labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: _WindowChip(
                  label: AllTempsTimeWindows.labels[i],
                  selected:
                      selectedWindow == AllTempsTimeWindows.durations[i],
                  onTap: () => onPresetTap(i),
                ),
              ),
            if (extraLabel != null && extraWindow != null && onExtraTap != null)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: _WindowChip(
                  label: extraLabel!,
                  selected: selectedWindow == extraWindow,
                  onTap: onExtraTap!,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AllTempsMultiGraphState extends State<AllTempsMultiGraph> {
  late double _windowSec;
  double _panSec = 0;
  double _startWindowSec = 0;
  double _startYZoom = 1;
  double _yZoom = 1;
  double _plotWidth = 1;
  double? _scrubFrac;

  static const _left = 36.0;
  static const _minSec = 15 * 60.0;
  static const _maxSec = 24 * 3600.0;

  @override
  void initState() {
    super.initState();
    _syncWindow();
  }

  @override
  void didUpdateWidget(covariant AllTempsMultiGraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.window != widget.window) {
      _syncWindow();
      _panSec = 0;
      _scrubFrac = null;
    }
  }

  void _syncWindow() {
    _windowSec = widget.window.inSeconds.toDouble().clamp(_minSec, _maxSec);
  }

  double get _maxPanSec {
    final oldest = _oldestSample();
    if (oldest == null) return 0;
    final span = DateTime.now().difference(oldest).inSeconds.toDouble();
    return math.max(0, span - _windowSec);
  }

  DateTime? _oldestSample() {
    DateTime? first;
    for (final s in widget.series) {
      if (!s.enabled) continue;
      final t = s.history.firstAt;
      if (t != null && (first == null || t.isBefore(first))) first = t;
    }
    return first;
  }

  /// When history is shorter than the chip, shrink so the cook starts on
  /// the left and ends at now. Longer history keeps the full preset scale.
  Duration _visibleWindow() {
    final nominal = Duration(seconds: _windowSec.round());
    if (_panSec > 0) return nominal;
    return AllTempsTimeWindows.clampToHistory(nominal, _oldestSample());
  }

  void _onScaleStart(ScaleStartDetails d) {
    _startWindowSec = _windowSec;
    _startYZoom = _yZoom;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    setState(() {
      if (d.pointerCount >= 2) {
        final hs = d.horizontalScale.isFinite && d.horizontalScale > 0
            ? d.horizontalScale
            : d.scale;
        final vs = d.verticalScale.isFinite && d.verticalScale > 0
            ? d.verticalScale
            : d.scale;
        _windowSec = (_startWindowSec / hs).clamp(_minSec, _maxSec);
        _yZoom = (_startYZoom / vs).clamp(0.35, 3.5);
        if (_plotWidth > 0) {
          _panSec += d.focalPointDelta.dx / _plotWidth * _windowSec;
        }
      } else {
        final x = d.localFocalPoint.dx;
        if (x >= _left && x <= _left + _plotWidth) {
          // 1 = start of the trace (left), 0 = newer edge (right).
          _scrubFrac = (1 - (x - _left) / _plotWidth).clamp(0.0, 1.0);
        }
      }
      _panSec = _panSec.clamp(0, _maxPanSec);
    });
  }

  bool get _hasPlotHeader =>
      (widget.plotTitle != null && widget.plotTitle!.isNotEmpty) ||
      (widget.plotTitleRight != null && widget.plotTitleRight!.isNotEmpty);

  Widget _plotHeaderRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Row(
        children: [
          if (widget.plotTitle != null && widget.plotTitle!.isNotEmpty)
            Expanded(
              child: Text(
                widget.plotTitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.plotTitleColor ?? const Color(0xFFEAB308),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            )
          else
            const Spacer(),
          if (widget.plotTitleRight != null &&
              widget.plotTitleRight!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                widget.plotTitleRight!,
                maxLines: 1,
                style: TextStyle(
                  color:
                      widget.plotTitleRightColor ?? const Color(0xFFFF5F3C),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final end = DateTime.now().subtract(Duration(seconds: _panSec.round()));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _scrubFrac = null),
      onScaleStart: _onScaleStart,
      onScaleUpdate: _onScaleUpdate,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: CookTheme.card,
          borderRadius: BorderRadius.circular(14),
          border: CookTheme.graphCardBorder,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_hasPlotHeader) _plotHeaderRow(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) {
                    _plotWidth = math.max(1, c.maxWidth - _left - 2);
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CustomPaint(
                        painter: _AllTempsPainter(
                          series:
                              widget.series.where((e) => e.enabled).toList(),
                          setpointF: widget.setpointF,
                          unitsFahrenheit: widget.unitsFahrenheit,
                          window: _visibleWindow(),
                          elapsedOrigin: widget.elapsedOrigin,
                          end: end,
                          yZoom: _yZoom,
                          scrubFrac: _scrubFrac,
                          scaler: MediaQuery.textScalerOf(context),
                          showValueTags: widget.showValueTags,
                          doorEvents: widget.doorEvents,
                        ),
                        child: const SizedBox.expand(),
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

class _WindowChip extends StatelessWidget {
  const _WindowChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: CookTheme.card,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? CookTheme.neon : Colors.transparent,
              width: 1.4,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? CookTheme.neon : CookTheme.muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

bool _sameDoorTimes(List<DateTime> a, List<DateTime> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _AllTempsPainter extends CustomPainter {
  _AllTempsPainter({
    required this.series,
    required this.setpointF,
    required this.unitsFahrenheit,
    required this.window,
    required this.end,
    required this.elapsedOrigin,
    required this.yZoom,
    required this.scrubFrac,
    required this.scaler,
    this.showValueTags = true,
    this.doorEvents = const [],
  });

  final List<AllTempsGraphSeries> series;
  final double? setpointF;
  final bool unitsFahrenheit;
  final Duration window;
  final DateTime end;
  final DateTime? elapsedOrigin;
  final double yZoom;
  final double? scrubFrac;
  final TextScaler scaler;
  final bool showValueTags;
  final List<DateTime> doorEvents;

  static const _left = 36.0;
  static const _bottomAxis = 34.0;

  static double _niceStep(double range) {
    final raw = range / 4;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    for (final m in const [1.0, 2.0, 5.0, 10.0]) {
      if (raw <= m * mag) return m * mag;
    }
    return 10 * mag;
  }

  static String _shortLabel(String label) {
    final t = label.trim();
    if (t.length <= 10) return t;
    final first = t.split(RegExp(r'\s+')).first;
    if (first.length <= 12) return first;
    return '${t.substring(0, 9)}...';
  }

  static String _scrubSeriesLabel(String label) {
    final t = _shortLabel(label);
    if (t.length <= 8) return t;
    return '${t.substring(0, 7)}...';
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);

    final axisOriginEarly = _axisOrigin(end);
    final doorInWindow = <DateTime>[
      for (final t in doorEvents)
        if (!t.isBefore(axisOriginEarly) && !t.isAfter(end)) t,
    ];
    final topPad = doorInWindow.isEmpty ? 10.0 : 44.0;
    final hasRight = series.any((s) => s.rightAxis);
    final rightPad = hasRight ? 28.0 : 2.0;
    final dataBottom = size.height - _bottomAxis;
    final dataPlot = Rect.fromLTWH(
      _left,
      topPad,
      size.width - _left - rightPad,
      dataBottom - topPad,
    );
    final axisTop = dataBottom;

    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..color = const Color(0xFF0F1419),
    );
    canvas.drawRect(dataPlot, Paint()..color = const Color(0xFF0F1419));

    var ymin = 50.0;
    var ymax = 250.0;
    var rymin = 400.0;
    var rymax = 900.0;
    var sawRight = false;
    for (final s in series) {
      for (final pt in s.history.samplesInWindow(window, end)) {
        if (s.rightAxis) {
          sawRight = true;
          if (pt.value < rymin) rymin = pt.value;
          if (pt.value > rymax) rymax = pt.value;
        } else {
          if (pt.value < ymin) ymin = pt.value;
          if (pt.value > ymax) ymax = pt.value;
        }
      }
    }
    if (setpointF != null && setpointF!.isFinite) {
      ymin = math.min(ymin, setpointF! - 10);
      ymax = math.max(ymax, setpointF! + 10);
    }
    ymin = math.max(0, ymin - 10);
    ymax = ymax + 10;
    final step = _niceStep(ymax - ymin);
    ymin = (ymin / step).floor() * step;
    ymax = (ymax / step).ceil() * step;
    final mid = (ymin + ymax) / 2;
    final half = (ymax - ymin) / 2 / yZoom.clamp(0.35, 3.5);
    ymin = math.max(0, mid - half);
    ymax = mid + half;
    final span = math.max(step, ymax - ymin);
    if (sawRight) {
      rymin = math.max(0, rymin - 40);
      rymax = rymax + 40;
    }
    final rstep = _niceStep(math.max(40, rymax - rymin));
    rymin = (rymin / rstep).floor() * rstep;
    rymax = (rymax / rstep).ceil() * rstep;
    final rspan = math.max(rstep, rymax - rymin);

    final labelStyle = TextStyle(
      color: CookTheme.muted,
      fontSize: 9,
      fontWeight: FontWeight.w600,
    );
    _text(
      canvas,
      _formatInspectTime(end),
      Offset(dataPlot.right - 36, dataPlot.top + 2),
      labelStyle,
    );

    canvas.save();
    canvas.clipRect(dataPlot);
    for (var v = ymin; v <= ymax + 0.01; v += step) {
      final y = dataPlot.bottom - (v - ymin) / span * dataPlot.height;
      canvas.drawLine(
        Offset(dataPlot.left, y),
        Offset(dataPlot.right, y),
        Paint()
          ..color = CookTheme.muted.withValues(alpha: 0.15)
          ..strokeWidth = 1,
      );
    }
    if (setpointF != null && setpointF!.isFinite) {
      final sy = dataPlot.bottom - (setpointF! - ymin) / span * dataPlot.height;
      final p = Paint()
        ..color = CookTheme.graphSetLine
        ..strokeWidth = 1;
      for (var x = dataPlot.left; x < dataPlot.right; x += 6) {
        canvas.drawLine(Offset(x, sy), Offset(x + 3, sy), p);
      }
    }
    final axisOrigin = _axisOrigin(end);
    for (final s in series) {
      if (s.rightAxis) {
        _drawSeries(canvas, dataPlot, s, rymin, rspan, end, axisOrigin);
      } else {
        _drawSeries(canvas, dataPlot, s, ymin, span, end, axisOrigin);
      }
    }
    canvas.restore();

    for (var v = ymin; v <= ymax + 0.01; v += step) {
      final y = dataPlot.bottom - (v - ymin) / span * dataPlot.height;
      if (y > dataPlot.bottom - 11) continue;
      _text(
        canvas,
        TempUnits.format(v, unitsFahrenheit, includeUnit: false),
        Offset(dataPlot.left - 4, y),
        labelStyle,
        right: true,
        yClamp: dataPlot,
      );
    }
    if (hasRight) {
      for (var v = rymin; v <= rymax + 0.01; v += rstep) {
        final y = dataPlot.bottom - (v - rymin) / rspan * dataPlot.height;
        _text(
          canvas,
          TempUnits.format(v, unitsFahrenheit, includeUnit: false),
          Offset(dataPlot.right + 2, y - 5),
          labelStyle,
        );
      }
    }

    final ticks = timeTicks(
      window,
      DateTime.now().difference(end),
      elapsedOrigin: elapsedOrigin,
      viewEnd: end,
    );
    for (final t in ticks) {
      final ago = t.fromRight * window.inMilliseconds +
          DateTime.now().difference(end).inMilliseconds;
      final at = end.subtract(Duration(milliseconds: ago.round()));
      final x = _xAt(at, axisOrigin, dataPlot);
      if (x < dataPlot.left - 2 || x > dataPlot.right + 2) continue;
      if (x < dataPlot.left + 26) continue;
      _text(
        canvas,
        t.label,
        Offset(x, dataPlot.bottom + 3),
        labelStyle,
        center: true,
        size: size,
      );
    }
    _drawDoorPills(canvas, dataPlot, doorInWindow, axisOriginEarly);

    _text(
      canvas,
      'Time',
      Offset(dataPlot.left + dataPlot.width / 2, axisTop + 18),
      labelStyle,
      center: true,
      size: size,
    );

    if (showValueTags) {
    final scrubFracClamped = scrubFrac?.clamp(0.0, 1.0);
    final newest = _newestSample(end);
    // Finger left is the start of the trace. Newer time is to the right.
    final fromLeft = scrubFracClamped == null
        ? null
        : (1.0 - scrubFracClamped);
    final scrubX = fromLeft == null
        ? (newest == null
            ? dataPlot.left
            : _xAt(newest, axisOrigin, dataPlot))
        : dataPlot.left + fromLeft * dataPlot.width;
    final inspectTime = fromLeft == null
        ? (newest ?? axisOrigin)
        : axisOrigin.add(
            Duration(
              milliseconds: (fromLeft * window.inMilliseconds).round(),
            ),
          );

    canvas.save();
    canvas.clipRect(dataPlot);
    canvas.drawLine(
      Offset(scrubX, dataPlot.top),
      Offset(scrubX, dataPlot.bottom),
      Paint()
        ..color = Colors.white.withValues(alpha: scrubFrac == null ? 0.35 : 0.55)
        ..strokeWidth = 1,
    );

    final annotations = <({
      Color color,
      double tempF,
      double anchorY,
      String text,
    })>[];
    for (final s in series) {
      final v = s.history.valueAtTime(inspectTime);
      if (v == null) continue;
      final anchorY = s.rightAxis
          ? dataPlot.bottom - (v - rymin) / rspan * dataPlot.height
          : dataPlot.bottom - (v - ymin) / span * dataPlot.height;
      canvas.drawCircle(
        Offset(scrubX, anchorY),
        2.5,
        Paint()..color = s.color,
      );
      final tag =
          '${_scrubSeriesLabel(s.label)} ${TempUnits.format(v, unitsFahrenheit, includeUnit: true)}';
      annotations.add((
        color: s.color,
        tempF: v,
        anchorY: anchorY,
        text: tag,
      ));
    }
    canvas.restore();

    _drawScrubValueLabels(
      canvas,
      dataPlot: dataPlot,
      scrubX: scrubX,
      entries: annotations,
    );

    if (scrubFrac != null) {
      _text(
        canvas,
        _formatInspectTime(inspectTime),
        Offset(
          scrubX.clamp(dataPlot.left, dataPlot.right),
          dataPlot.top + 2,
        ),
        labelStyle.copyWith(color: CookTheme.fg, fontSize: 8),
        center: true,
      );
    }
    }

    canvas.restore();
  }

  /// Narrow blue pill, word DOOR written vertically, just above the plot.
  void _drawDoorPills(
    Canvas canvas,
    Rect dataPlot,
    List<DateTime> times,
    DateTime axisOrigin,
  ) {
    if (times.isEmpty) return;
    const blue = Color(0xFF3B82F6);
    const pillW = 14.0;
    const pillH = 34.0;
    var lastX = -999.0;
    final style = TextStyle(
      color: Colors.white,
      fontSize: 8,
      fontWeight: FontWeight.w700,
      height: 1,
    );
    for (final t in times) {
      var x = _xAt(t, axisOrigin, dataPlot);
      if (x - lastX < 16) x = math.min(dataPlot.right - 8, lastX + 16);
      lastX = x;
      final center = Offset(x, dataPlot.top - pillH / 2 - 1);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: pillW, height: pillH),
          const Radius.circular(7),
        ),
        Paint()..color = blue,
      );
      final tp = TextPainter(
        text: TextSpan(text: 'DOOR', style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(-math.pi / 2);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }
  }

  String _formatInspectTime(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    final ap = t.hour >= 12 ? 'p' : 'a';
    return '$h:$m$ap';
  }

  /// Labels at the scrub line: Y follows each series; nudge apart if overlapping.
  void _drawScrubValueLabels(
    Canvas canvas, {
    required Rect dataPlot,
    required double scrubX,
    required List<
        ({
          Color color,
          double tempF,
          double anchorY,
          String text,
        })> entries,
  }) {
    if (entries.isEmpty) return;

    const minStackGap = 15.0;
    final minY = dataPlot.top + 2;
    final maxY = dataPlot.bottom - 4;

    final sorted = entries.toList()
      ..sort((a, b) => a.anchorY.compareTo(b.anchorY));

    final style = TextStyle(
      fontSize: 8,
      fontWeight: FontWeight.w600,
      height: 1.1,
    );

    final layouts = <TextPainter>[];
    for (final entry in sorted) {
      final tp = TextPainter(
        text: TextSpan(
          text: entry.text,
          style: style.copyWith(color: entry.color),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
        ellipsis: '...',
      )..layout(maxWidth: dataPlot.width * 0.42);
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

    final clip = Rect.fromLTRB(
      dataPlot.left,
      dataPlot.top,
      dataPlot.right,
      dataPlot.bottom,
    );
    canvas.save();
    canvas.clipRect(clip);

    for (var i = 0; i < sorted.length; i++) {
      final tp = layouts[i];
      final labelH = tp.height;
      final y = ys[i].clamp(minY, maxY) - labelH / 2;

      var labelX = scrubX + 5;
      if (labelX + tp.width > dataPlot.right - 2) {
        labelX = scrubX - tp.width - 5;
      }
      labelX = labelX.clamp(dataPlot.left + 2, dataPlot.right - tp.width - 2);

      final bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(labelX - 2, y - 1, tp.width + 4, labelH + 2),
        const Radius.circular(2),
      );
      canvas.drawRRect(
        bg,
        Paint()..color = const Color(0xFF0F1419).withValues(alpha: 0.9),
      );
      tp.paint(canvas, Offset(labelX, y));
    }
    canvas.restore();
  }

  /// Left edge of the visible window. [window] is already clamped to
  /// history when needed, so now lands on the right edge.
  DateTime _axisOrigin(DateTime end) => end.subtract(window);

  DateTime? _newestSample(DateTime end) {
    DateTime? newest;
    for (final s in series) {
      for (final pt in s.history.samplesInWindow(window, end)) {
        if (newest == null || pt.at.isAfter(newest)) newest = pt.at;
      }
    }
    return newest;
  }

  double _xAt(DateTime at, DateTime origin, Rect plot) {
    final winMs = math.max(window.inMilliseconds, 1);
    final fromLeft = at.difference(origin).inMilliseconds / winMs;
    return plot.left + fromLeft.clamp(0.0, 1.0) * plot.width;
  }

  void _drawSeries(
    Canvas canvas,
    Rect plot,
    AllTempsGraphSeries s,
    double ymin,
    double span,
    DateTime end,
    DateTime origin,
  ) {
    final pts = s.history.samplesInWindow(window, end);
    if (pts.isEmpty) return;
    final paint = Paint()
      ..color = s.color
      ..strokeWidth = s.dashed ? 1.2 : 2
      ..style = PaintingStyle.stroke;
    if (pts.length == 1) {
      final y = plot.bottom - (pts.first.value - ymin) / span * plot.height;
      canvas.drawCircle(
        Offset(_xAt(pts.first.at, origin, plot), y),
        2.5,
        Paint()..color = s.color,
      );
      return;
    }
    final path = Path();
    var started = false;
    for (final pt in pts) {
      final x = _xAt(pt.at, origin, plot);
      final y = plot.bottom - (pt.value - ymin) / span * plot.height;
      if (!started) {
        path.moveTo(x, y);
        started = true;
      } else {
        path.lineTo(x, y);
      }
    }
    if (s.dashed) {
      _drawDashedPath(canvas, path, paint);
    } else {
      canvas.drawPath(path, paint);
    }
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < m.length) {
        final len = math.min(4, m.length - dist);
        canvas.drawPath(m.extractPath(dist, dist + len), paint);
        dist += 8;
      }
    }
  }

  void _text(
    Canvas canvas,
    String s,
    Offset at,
    TextStyle style, {
    bool center = false,
    bool right = false,
    Rect? yClamp,
    Size? size,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    var o = at;
    if (right) {
      var cy = at.dy;
      if (yClamp != null) {
        cy = cy.clamp(
          yClamp.top + tp.height / 2,
          yClamp.bottom - tp.height / 2,
        );
      }
      var dx = at.dx - tp.width;
      if (size != null) {
        dx = dx.clamp(2.0, size.width - tp.width - 2);
      }
      o = Offset(dx, cy - tp.height / 2);
    } else if (center) {
      var dx = at.dx - tp.width / 2;
      if (size != null) {
        dx = dx.clamp(0.0, size.width - tp.width);
      }
      o = Offset(dx, at.dy);
    }
    tp.paint(canvas, o);
  }

  @override
  bool shouldRepaint(covariant _AllTempsPainter oldDelegate) {
    return oldDelegate.window != window ||
        oldDelegate.end != end ||
        oldDelegate.scrubFrac != scrubFrac ||
        oldDelegate.yZoom != yZoom ||
        oldDelegate.setpointF != setpointF ||
        oldDelegate.unitsFahrenheit != unitsFahrenheit ||
        oldDelegate.series.length != series.length ||
        oldDelegate.showValueTags != showValueTags ||
        !_sameDoorTimes(oldDelegate.doorEvents, doorEvents);
  }
}
