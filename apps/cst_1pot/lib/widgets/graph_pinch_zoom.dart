import 'package:flutter/material.dart';

/// Time windows shared by Home and Graph pinch / +/- zoom.
abstract final class GraphTimeWindows {
  static const values = <Duration>[
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 60),
    Duration(minutes: 120),
    Duration(minutes: 240),
  ];

  static int zoomIn(int idx) => (idx - 1).clamp(0, values.length - 1);
  static int zoomOut(int idx) => (idx + 1).clamp(0, values.length - 1);
}

/// Two-finger pinch in/out. Does not steal one-finger scroll.
class PinchZoomListener extends StatefulWidget {
  const PinchZoomListener({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.child,
    this.onTap,
    this.onPanDx,
    this.onPanStart,
    this.onPanEnd,
  });

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback? onTap;

  /// One-finger horizontal drag, pixels (positive = finger right).
  final ValueChanged<double>? onPanDx;

  /// One-finger horizontal drag start / end (end gets fling velocity).
  final VoidCallback? onPanStart;
  final ValueChanged<DragEndDetails>? onPanEnd;
  final Widget child;

  @override
  State<PinchZoomListener> createState() => _PinchZoomListenerState();
}

class _PinchZoomListenerState extends State<PinchZoomListener> {
  static const _step = 1.18;
  final _pts = <int, Offset>{};
  double? _lastDist;

  double? _dist() {
    if (_pts.length != 2) return null;
    final v = _pts.values.toList();
    return (v[0] - v[1]).distance;
  }

  void _down(PointerDownEvent e) {
    _pts[e.pointer] = e.position;
    if (_pts.length == 2) _lastDist = _dist();
  }

  void _move(PointerMoveEvent e) {
    if (!_pts.containsKey(e.pointer)) return;
    _pts[e.pointer] = e.position;
    final last = _lastDist;
    final d = _dist();
    if (last == null || d == null || last < 8) return;
    final ratio = d / last;
    if (ratio >= _step) {
      _lastDist = d;
      widget.onZoomIn();
    } else if (ratio <= 1 / _step) {
      _lastDist = d;
      widget.onZoomOut();
    }
  }

  void _up(PointerEvent e) {
    _pts.remove(e.pointer);
    if (_pts.length < 2) _lastDist = null;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.onTap,
        onHorizontalDragStart: widget.onPanStart == null
            ? null
            : (_) => widget.onPanStart!(),
        onHorizontalDragEnd: widget.onPanEnd == null
            ? null
            : (d) {
                if (_pts.length >= 2) return;
                widget.onPanEnd!(d);
              },
        onHorizontalDragUpdate: widget.onPanDx == null
            ? null
            : (d) {
                if (_pts.length >= 2) return;
                widget.onPanDx!(d.delta.dx);
              },
        child: widget.child,
      ),
    );
  }
}
