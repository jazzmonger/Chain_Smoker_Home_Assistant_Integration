import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../temp_units.dart';
import 'ha_tablet_theme.dart';

/// Circular chamber dial with Fan / Auger / Ign and Cloud / BLE / Wi-Fi rails.
class HaTabletGauge extends StatelessWidget {
  const HaTabletGauge({
    super.key,
    required this.chamberF,
    required this.firepotF,
    required this.setpointF,
    required this.unitsFahrenheit,
    required this.fanOn,
    required this.augerOn,
    required this.ignOn,
    required this.cloudOn,
    required this.bleOn,
    required this.wifiOn,
  });

  final double? chamberF;
  final double? firepotF;
  final double setpointF;
  final bool unitsFahrenheit;
  final bool fanOn;
  final bool augerOn;
  final bool ignOn;
  final bool cloudOn;
  final bool bleOn;
  final bool wifiOn;

  @override
  Widget build(BuildContext context) {
    final chamber = chamberF == null
        ? '--'
        : TempUnits.format(chamberF!, unitsFahrenheit, includeUnit: false);
    final fire = firepotF == null
        ? '--'
        : TempUnits.format(firepotF!, unitsFahrenheit, includeUnit: false);
    final unit = TempUnits.suffix(unitsFahrenheit);
    final frac = ((setpointF - 140) / (450 - 140)).clamp(0.08, 1.0);

    return SizedBox(
      height: 168,
      child: Row(
        children: [
          _Rail(
            items: [
              _RailItem(Icons.air, 'Fan', fanOn),
              _RailItem(Icons.precision_manufacturing_outlined, 'Auger', augerOn),
              _RailItem(Icons.local_fire_department, 'Ign', ignOn),
            ],
          ),
          Expanded(
            child: CustomPaint(
              painter: _RingPainter(fraction: frac),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: chamber,
                            style: const TextStyle(
                              color: HaTabletTheme.fg,
                              fontSize: 40,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                          TextSpan(
                            text: unit,
                            style: const TextStyle(
                              color: HaTabletTheme.fg,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'CHAMBER',
                      style: TextStyle(
                        color: HaTabletTheme.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'FIREPOT $fire$unit',
                      style: const TextStyle(
                        color: HaTabletTheme.fire,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _Rail(
            items: [
              _RailItem(Icons.cloud_outlined, 'Cloud', cloudOn),
              _RailItem(Icons.bluetooth, 'BLE', bleOn),
              _RailItem(Icons.wifi, 'Wi-Fi', wifiOn),
            ],
          ),
        ],
      ),
    );
  }
}

class _RailItem {
  const _RailItem(this.icon, this.label, this.on);
  final IconData icon;
  final String label;
  final bool on;
}

class _Rail extends StatelessWidget {
  const _Rail({required this.items});
  final List<_RailItem> items;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 46,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Icon(
              items[i].icon,
              size: 16,
              color: items[i].on ? HaTabletTheme.gold : HaTabletTheme.muted,
            ),
            Text(
              items[i].label,
              style: TextStyle(
                color: items[i].on ? HaTabletTheme.fg : HaTabletTheme.muted,
                fontSize: 9,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.fraction});
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 8;
    const start = math.pi * 0.75;
    const sweep = math.pi * 1.5;
    final track = Paint()
      ..color = const Color(0xFF1E2A33)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    final live = Paint()
      ..shader = const SweepGradient(
        startAngle: start,
        endAngle: start + sweep,
        colors: [Color(0xFF149AA3), HaTabletTheme.cyan],
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      sweep,
      false,
      track,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      sweep * fraction,
      false,
      live,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.fraction != fraction;
}
