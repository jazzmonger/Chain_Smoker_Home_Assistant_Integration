import 'dart:async';

import 'package:flutter/material.dart';

import '../../cook_theme.dart';
import '../../demo/demo_cook.dart';
import '../../esphome_link.dart';
import '../../models/device_state.dart';
import '../../more_ui.dart';
import '../../temp_units.dart';
import '../../widgets/cst_settings_list.dart';
import '../../widgets/settings_numeric_stepper.dart';

/// Three-bath Steinhart calibration for one meat probe. The phone owns the
/// steps. The controller stores the ohms and the coefficients.
class ProbeCalWizard extends StatefulWidget {
  const ProbeCalWizard({
    super.key,
    required this.link,
    required this.probeIndex,
    this.demo,
  });

  final EsphomeLink link;
  final DemoCook? demo;

  /// 0..3, Probe 1..4.
  final int probeIndex;

  @override
  State<ProbeCalWizard> createState() => _ProbeCalWizardState();
}

class _ProbeCalWizardState extends State<ProbeCalWizard> {
  static const _steps = ['ice', 'mid', 'boil'];
  final List<double> _known = [32, 122, 212];
  int _step = 0;
  bool _busy = false;
  String? _note;

  @override
  void initState() {
    super.initState();
    unawaited(_reset());
  }

  bool get _demoOn => widget.demo != null && widget.demo!.running;

  DeviceState get _shown =>
      _demoOn ? widget.demo!.state : widget.link.state.value;

  Future<void> _reset() async {
    if (_demoOn) return;
    try {
      await widget.link.setMeatCalStep(
        probeIndex: widget.probeIndex,
        step: 'reset',
      );
    } catch (_) {}
  }

  String _reading(DeviceState live) {
    final want = 'meat${widget.probeIndex + 1}';
    for (final p in live.probesLocal.probes) {
      if (p.id.toLowerCase() != want) continue;
      final t = p.tempF;
      if (t == null || !t.isFinite) break;
      return TempUnits.format(t, live.unitsFahrenheit);
    }
    return '--';
  }

  void _nudge(int dir) {
    if (_busy || _step > 2 || dir == 0) return;
    final uf = _shown.unitsFahrenheit;
    final stepF = uf ? 1.0 : 1.8;
    var v = _known[_step] + stepF * dir;
    if (v < -40) v = -40;
    if (v > 300) v = 300;
    setState(() {
      _known[_step] = v;
      _note = null;
    });
  }

  Future<void> _next() async {
    if (_busy || _step > 2) return;
    if (_reading(_shown) == '--') {
      setState(() => _note = 'Wait for a probe reading');
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    if (_demoOn) {
      setState(() {
        _busy = false;
        _step += 1;
      });
      return;
    }
    try {
      await widget.link.setMeatCalStep(
        probeIndex: widget.probeIndex,
        step: _steps[_step],
        tempF: _known[_step],
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _step += 1;
      });
    } catch (e) {
      if (!mounted) return;
      final rejected = '$e'.contains('rejected');
      setState(() {
        _busy = false;
        _note = rejected
            ? (_step == 2
                ? 'Check the three readings'
                : 'Wait for a probe reading')
            : 'Controller did not confirm the calibration';
      });
    }
  }

  Future<void> _save(int slot) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    if (_demoOn) {
      widget.demo!.applyDemoLinkFields({
        'meat_cal': 'save',
        'slot': slot,
        'meat_probe': widget.probeIndex + 1,
      });
      if (!mounted) return;
      Navigator.of(context).pop();
      return;
    }
    try {
      await widget.link.setMeatCalStep(
        probeIndex: widget.probeIndex,
        step: 'save',
        slot: slot,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      final rejected = '$e'.contains('rejected');
      setState(() {
        _busy = false;
        _note = rejected
            ? 'Check the three readings'
            : 'Controller did not confirm the calibration';
      });
    }
  }

  String _slotName(DeviceState live, int slot) {
    if (slot < live.meatCalNames.length &&
        live.meatCalNames[slot].trim().isNotEmpty) {
      return live.meatCalNames[slot];
    }
    return 'Custom ${slot + 1}';
  }

  @override
  Widget build(BuildContext context) {
    final probe = widget.probeIndex + 1;
    final demoCook = widget.demo;
    return ListenableBuilder(
      listenable: demoCook == null
          ? widget.link.state
          : Listenable.merge([widget.link.state, demoCook]),
      builder: (context, _) {
        final live = _shown;
        final uf = live.unitsFahrenheit;
        final title = switch (_step) {
          0 => 'Ice bath',
          1 => 'Middle bath',
          2 => 'Boiling water',
          _ => 'Save this calibration',
        };
        final instruction = switch (_step) {
          0 => 'Put the probe in an ice bath',
          1 => uf ? 'Aim for 122 F' : 'Aim for 50 C',
          2 => _note == 'Check the three readings'
              ? 'Check the three readings'
              : 'Put the probe in boiling water',
          _ => 'Pick a slot for probe $probe',
        };
        final known = TempUnits.format(_known[_step.clamp(0, 2)], uf);
        return GxSettingsScaffold(
          path: const ['Settings', 'Meat probes', 'Calibrate'],
          body: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                alignment: Alignment.topCenter,
                fit: StackFit.expand,
                children: [
                  ...previousChildren,
                  ?currentChild,
                ],
              );
            },
            transitionBuilder: (child, animation) {
              final incoming = child.key == ValueKey<int>(_step);
              final slide = Tween<Offset>(
                begin: Offset(incoming ? 1 : -1, 0),
                end: Offset.zero,
              ).animate(animation);
              return ClipRect(
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: ListView(
            key: ValueKey<int>(_step),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Text('Probe $probe', style: MoreUi.captionStyle),
              const SizedBox(height: 4),
              Text(
                title,
                style: MoreUi.pageTitleStyle.copyWith(
                  color: const Color(0xFF22D3EE),
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 8),
              Text(instruction, style: MoreUi.bodyStyle),
              if (_step <= 2) ...[
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _BathCup(kind: 0, active: _step == 0),
                    const SizedBox(width: 4),
                    _BathCup(kind: 1, active: _step == 1),
                    const SizedBox(width: 4),
                    _BathCup(kind: 2, active: _step == 2),
                    const Spacer(),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: const Color(0xFFEAB308),
                          width: 1.5,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text(
                          _reading(live),
                          style: const TextStyle(
                            color: Color(0xFFEAB308),
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                CstSettingsSection(
                  header: 'Known temperature',
                  children: [
                    CstSettingsRow(
                      title: 'Bath',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          settingsStepperButton(context, '-', () => _nudge(-1)),
                          settingsStepperCenter(
                            context,
                            text: known,
                            onTap: () {},
                          ),
                          settingsStepperButton(context, '+', () => _nudge(1)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              if (_note != null && _note != instruction) ...[
                const SizedBox(height: 12),
                Text(
                  _note!,
                  style: MoreUi.bodyStyle.copyWith(color: CookTheme.error),
                ),
              ],
              const SizedBox(height: 20),
              if (_step <= 2)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF22D3EE),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _busy ? null : _next,
                        child: const Text('Next'),
                      ),
                    ),
                  ],
                )
              else ...[
                for (var slot = 0; slot < 2; slot++) ...[
                  if (slot > 0) const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF22D3EE),
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _busy ? null : () => _save(slot),
                      child: Text(_slotName(live, slot)),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
              ],
              if (_step == 0) ...[
                const SizedBox(height: 28),
                Text(
                  'How to calibrate',
                  style: MoreUi.bodyStyle.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text('Use three cups of water.', style: MoreUi.bodyStyle),
                const SizedBox(height: 8),
                Text('1. Ice water', style: MoreUi.bodyStyle),
                Text(
                  uf ? '2. Water at about 125 F' : '2. Water at about 50 C',
                  style: MoreUi.bodyStyle,
                ),
                Text('3. Boiling water', style: MoreUi.bodyStyle),
                const SizedBox(height: 8),
                Text(
                  'Put the probe in the cup. Wait 2 to 3 minutes for the temperature to settle, then tap Next.',
                  style: MoreUi.bodyStyle,
                ),
              ],
            ],
            ),
          ),
        );
      },
    );
  }
}

class _BathCup extends StatelessWidget {
  const _BathCup({required this.kind, required this.active});

  /// 0 ice, 1 middle, 2 boiling.
  final int kind;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final label = switch (kind) {
      0 => 'Ice',
      1 => 'Medium',
      _ => 'Boiling',
    };
    return SizedBox(
      width: 68,
      child: Column(
        children: [
          SizedBox(
            width: 56,
            height: 72,
            child: CustomPaint(
              painter: _CupPainter(kind: kind, active: active),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: MoreUi.captionStyle.copyWith(
              color: active ? const Color(0xFF22D3EE) : MoreUi.muted,
              fontWeight: active ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _CupPainter extends CustomPainter {
  _CupPainter({required this.kind, required this.active});

  final int kind;
  final bool active;

  static const _cyan = Color(0xFF22D3EE);
  static const _ice = Color(0xFF67E8F9);
  static const _mid = Color(0xFF94A3B8);
  static const _hot = Color(0xFFEF4444);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final top = h * 0.34;
    final cup = Path()
      ..moveTo(w * 0.14, top)
      ..lineTo(w * 0.86, top)
      ..quadraticBezierTo(w * 0.80, h * 0.96, w * 0.66, h * 0.96)
      ..lineTo(w * 0.34, h * 0.96)
      ..quadraticBezierTo(w * 0.20, h * 0.96, w * 0.14, top)
      ..close();

    canvas.save();
    canvas.clipPath(cup);
    final water = Paint()
      ..color = switch (kind) {
        0 => _ice,
        1 => _mid,
        _ => _hot,
      };
    canvas.drawRect(Rect.fromLTWH(0, h * 0.52, w, h), water);
    if (kind == 0) {
      final ice = Paint()..color = const Color(0xFFF8FAFC);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.28, h * 0.56, w * 0.22, h * 0.16),
          const Radius.circular(2),
        ),
        ice,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.48, h * 0.66, w * 0.24, h * 0.14),
          const Radius.circular(2),
        ),
        ice,
      );
    } else if (kind == 2) {
      final bubble = Paint()..color = const Color(0xFFFFF1F2);
      canvas.drawCircle(Offset(w * 0.38, h * 0.70), 2.2, bubble);
      canvas.drawCircle(Offset(w * 0.55, h * 0.78), 1.6, bubble);
      canvas.drawCircle(Offset(w * 0.48, h * 0.62), 1.4, bubble);
    }
    canvas.restore();

    final line = Paint()
      ..color = active ? _cyan : const Color(0xFF71717A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 2.4 : 1.4;
    canvas.drawPath(cup, line);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(w * 0.50, top),
        width: w * 0.72,
        height: h * 0.12,
      ),
      line,
    );

    if (kind == 2) {
      final steam = Paint()
        ..color = const Color(0xFFE4E4E7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 3; i++) {
        final x = w * (0.32 + i * 0.18);
        final path = Path()
          ..moveTo(x, top - 4)
          ..quadraticBezierTo(x + 5, top - 12, x, top - 18)
          ..quadraticBezierTo(x - 5, top - 24, x, h * 0.04);
        canvas.drawPath(path, steam);
      }
    }
  }

  @override
  bool shouldRepaint(_CupPainter old) =>
      old.kind != kind || old.active != active;
}
