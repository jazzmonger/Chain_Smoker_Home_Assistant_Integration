import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../automation_semantics.dart';
import '../cook_theme.dart';
import '../temp_units.dart';

/// Hold the set pill 1s, then let go, for the setpoint wheel. Idle 1s after the
/// last wheel touch commits. While Heat is running, hold the same pill 2s to
/// start door mode. That hold does not open the wheel and does not change the set.
class SetTempWheel extends StatefulWidget {
  const SetTempWheel({
    super.key,
    required this.setpointF,
    required this.enabled,
    required this.onMinus,
    required this.onPlus,
    required this.onCommit,
    this.onDoorHold,
    this.doorHoldEnabled = false,
    this.doorActive = false,
    this.unitsFahrenheit = true,
    this.interiorScale = 1.0,
    this.setpointFontSize = 32,
  });

  final double setpointF;
  final bool unitsFahrenheit;
  final double interiorScale;
  final double setpointFontSize;
  final bool enabled;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final ValueChanged<double> onCommit;
  final VoidCallback? onDoorHold;
  final bool doorHoldEnabled;
  final bool doorActive;

  static const double minF = 140;
  static const double maxF = 450;
  static const double stepF = 5;

  static int get itemCount => ((maxF - minF) / stepF).round() + 1;

  static int indexFor(double f) {
    final i = ((f - minF) / stepF).round();
    return i.clamp(0, itemCount - 1);
  }

  static double valueFor(int index) => (minF + index * stepF).clamp(minF, maxF);

  @override
  State<SetTempWheel> createState() => _SetTempWheelState();
}

class _SetTempWheelState extends State<SetTempWheel> {
  static const _holdToOpen = Duration(seconds: 1);
  static const _idleToCommit = Duration(seconds: 1);

  double _selectedSize() => widget.setpointFontSize * 1.15;

  double _unselectedSize() => widget.setpointFontSize * 0.625 * 1.15;

  double _stepDiameter() => _RoundStep.baseDiameter * widget.interiorScale;

  bool _wheel = false;
  int _pointers = 0;
  Timer? _holdTimer;
  Timer? _doorTimer;
  Timer? _idleTimer;
  DateTime? _downAt;
  bool _doorFired = false;
  FixedExtentScrollController? _ctrl;
  int _selected = 0;

  // +/- press-and-hold auto-repeat (5 F steps). Tap = one onMinus/onPlus;
  // hold > 250 ms repeats it, 150 ms/step accelerating to 50 ms/step, until
  // release. The parent updates the shown value instantly and debounces the
  // send to the controller until the steps stop.
  static const _repeatDelay = Duration(milliseconds: 250);
  Timer? _repeatTimer;
  bool _repeating = false;
  int _repeatCount = 0;
  int _dir = 0;
  DateTime? _lastStepAt;

  void _fireStep() {
    final now = DateTime.now();
    if (_lastStepAt != null &&
        now.difference(_lastStepAt!) < const Duration(milliseconds: 50)) {
      return;
    }
    _lastStepAt = now;
    (_dir < 0 ? widget.onMinus : widget.onPlus)();
  }

  void _stepDown(int dir) {
    if (!widget.enabled) return;
    _repeatTimer?.cancel();
    _dir = dir;
    _repeating = false;
    _repeatCount = 0;
    _repeatTimer = Timer(_repeatDelay, _repeatTick);
  }

  void _repeatTick() {
    if (!mounted || _dir == 0) return;
    _repeating = true;
    _fireStep();
    HapticFeedback.selectionClick();
    _repeatCount++;
    final ms = (150 - _repeatCount * 10).clamp(50, 150);
    _repeatTimer = Timer(Duration(milliseconds: ms), _repeatTick);
  }

  void _stepUp({bool cancelled = false}) {
    _repeatTimer?.cancel();
    _repeatTimer = null;
    if (widget.enabled && _dir != 0 && !_repeating && !cancelled) {
      _fireStep();
    }
    _repeating = false;
    _dir = 0;
  }

  @override
  void dispose() {
    _repeatTimer?.cancel();
    _holdTimer?.cancel();
    _doorTimer?.cancel();
    _idleTimer?.cancel();
    _ctrl?.dispose();
    super.dispose();
  }

  void _startHold() {
    if (!widget.enabled || _wheel) return;
    _downAt = DateTime.now();
    _doorFired = false;
    _holdTimer?.cancel();
    _doorTimer?.cancel();
    if (widget.doorHoldEnabled && widget.onDoorHold != null) {
      _doorTimer = Timer(const Duration(seconds: 2), _fireDoor);
    } else {
      _holdTimer = Timer(_holdToOpen, _openWheel);
    }
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _doorTimer?.cancel();
    _doorTimer = null;
  }

  void _fireDoor() {
    if (!mounted) return;
    _doorFired = true;
    _holdTimer?.cancel();
    _holdTimer = null;
    _doorTimer = null;
    if (_wheel) {
      _idleTimer?.cancel();
      final ctrl = _ctrl;
      _ctrl = null;
      ctrl?.dispose();
      setState(() => _wheel = false);
    }
    widget.onDoorHold?.call();
    HapticFeedback.heavyImpact();
  }

  void _openWheel() {
    if (!mounted || _wheel) return;
    _idleTimer?.cancel();
    _ctrl?.dispose();
    _selected = SetTempWheel.indexFor(widget.setpointF);
    _ctrl = FixedExtentScrollController(initialItem: _selected);
    setState(() => _wheel = true);
    HapticFeedback.mediumImpact();
  }

  void _onPointerDown() {
    _pointers++;
    _idleTimer?.cancel();
    if (!_wheel) _startHold();
  }

  void _onPointerUp() {
    _pointers = (_pointers - 1).clamp(0, 32);
    final down = _downAt;
    final doorArmed = _doorTimer != null;
    _downAt = null;
    _cancelHold();
    if (_wheel && _pointers == 0) {
      _armIdle();
      return;
    }
    if (_doorFired || !doorArmed || down == null || _pointers != 0) return;
    final held = DateTime.now().difference(down);
    if (held >= _holdToOpen && held < const Duration(seconds: 2)) {
      _openWheel();
    }
  }

  void _armIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleToCommit, _commit);
  }

  void _commit() {
    if (!_wheel || !mounted) return;
    final v = SetTempWheel.valueFor(_selected);
    _idleTimer?.cancel();
    final ctrl = _ctrl;
    _ctrl = null;
    ctrl?.dispose();
    setState(() => _wheel = false);
    widget.onCommit(v);
    HapticFeedback.lightImpact();
  }

  Widget _holdArea(Widget child) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (_) => _onPointerDown(),
    onPointerUp: (_) => _onPointerUp(),
    onPointerCancel: (_) => _onPointerUp(),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: _wheel ? _holdArea(_buildWheel()) : _buildLabelRow(),
    );
  }

  /// Outline only while Heat is running after lighting (door hold), or while door mode is on.
  Widget _setReadout() {
    final text = Text(
      TempUnits.format(widget.setpointF, widget.unitsFahrenheit),
      style: TextStyle(
        color: widget.doorActive ? const Color(0xFF000000) : CookTheme.fg,
        fontSize: widget.setpointFontSize,
        fontWeight: FontWeight.w800,
        height: 1.0,
      ),
    );
    if (!widget.doorHoldEnabled && !widget.doorActive) return text;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: widget.doorActive ? const Color(0xFF22D3EE) : CookTheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.doorActive
              ? const Color(0xFF22D3EE)
              : CookTheme.separator,
          width: widget.doorActive ? 2 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: text,
      ),
    );
  }

  /// The -/+ circles are vertically centred on the set-temperature value line.
  Widget _buildLabelRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _RoundStep(
            plus: false,
            diameter: _stepDiameter(),
            semanticsLabel: AutomationSemantics.setpointMinus,
            enabled: widget.enabled,
            onDown: () => _stepDown(-1),
            onUp: _stepUp,
            onCancel: () => _stepUp(cancelled: true),
          ),
          Expanded(
            child: _holdArea(
              SizedBox(
                height: _stepDiameter(),
                child: Center(child: _setReadout()),
              ),
            ),
          ),
          _RoundStep(
            plus: true,
            diameter: _stepDiameter(),
            semanticsLabel: AutomationSemantics.setpointPlus,
            enabled: widget.enabled,
            onDown: () => _stepDown(1),
            onUp: _stepUp,
            onCancel: () => _stepUp(cancelled: true),
          ),
        ],
      ),
    );
  }

  Widget _buildWheel() {
    return SizedBox(
      height: 140,
      child: Stack(
        alignment: Alignment.center,
        children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: CookTheme.wheelSheet,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: CookTheme.tint, width: 1.2),
                    boxShadow: CookTheme.cardShadow,
                  ),
                  child: const SizedBox.expand(),
                ),
                IgnorePointer(
                  child: Container(
                    height: 52,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: CookTheme.tint.withValues(alpha: 0.45),
                      ),
                      color: CookTheme.tintSoft.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollStartNotification ||
                        n is ScrollUpdateNotification) {
                      _idleTimer?.cancel();
                    } else if (n is ScrollEndNotification) {
                      if (_pointers == 0) _armIdle();
                    }
                    return false;
                  },
                  child: ListWheelScrollView.useDelegate(
                    controller: _ctrl,
                    itemExtent: 50,
                    diameterRatio: 1.35,
                    perspective: 0.0035,
                    squeeze: 1.0,
                    overAndUnderCenterOpacity: 0.32,
                    physics: const FixedExtentScrollPhysics(),
                    onSelectedItemChanged: (i) {
                      setState(() => _selected = i);
                      HapticFeedback.selectionClick();
                    },
                    childDelegate: ListWheelChildBuilderDelegate(
                      childCount: SetTempWheel.itemCount,
                      builder: (context, i) {
                        final v = SetTempWheel.valueFor(i);
                        final on = i == _selected;
                        return Center(
                          child: Text(
                            TempUnits.format(v, widget.unitsFahrenheit),
                            style: TextStyle(
                              color: on ? CookTheme.fg : CookTheme.muted,
                              fontSize:
                                  on ? _selectedSize() : _unselectedSize(),
                              fontWeight: on
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              height: 1.0,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}

class _RoundStep extends StatelessWidget {
  const _RoundStep({
    required this.plus,
    required this.diameter,
    required this.enabled,
    required this.onDown,
    required this.onUp,
    required this.onCancel,
    this.semanticsLabel,
  });

  /// Previous 56 * 1.15 circle, enlarged another 15%.
  static const double baseDiameter = 56 * 1.15 * 1.15;

  final double diameter;
  final bool plus;
  final bool enabled;
  final VoidCallback onDown;
  final VoidCallback onUp;
  final VoidCallback onCancel;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticsLabel,
      button: true,
      enabled: enabled,
      // Accessibility / automation tap = one step.
      onTap: enabled
          ? () {
              onDown();
              onUp();
            }
          : null,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => onDown(),
        onPointerUp: (_) => onUp(),
        onPointerCancel: (_) => onCancel(),
        child: Container(
          width: diameter,
          height: diameter,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: CookTheme.elevatedFill,
            border: Border.all(color: CookTheme.tint, width: 2),
            boxShadow: CookTheme.cardShadow,
          ),
          // Painted glyph: exactly centred (font glyphs sit off-centre).
          child: CustomPaint(painter: _PlusMinusPainter(plus: plus)),
        ),
      ),
    );
  }
}

class _PlusMinusPainter extends CustomPainter {
  _PlusMinusPainter({required this.plus});

  final bool plus;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final half = size.shortestSide * 0.21;
    final p = Paint()
      ..color = CookTheme.tint
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawLine(c.translate(-half, 0), c.translate(half, 0), p);
    if (plus) {
      canvas.drawLine(c.translate(0, -half), c.translate(0, half), p);
    }
  }

  @override
  bool shouldRepaint(covariant _PlusMinusPainter old) => old.plus != plus;
}
