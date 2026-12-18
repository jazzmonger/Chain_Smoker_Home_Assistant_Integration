import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'onboarding_theme.dart';

/// Segmented ring spinner (completing registration).
class OnboardingRingProgress extends StatefulWidget {
  const OnboardingRingProgress({super.key, this.size = 200, this.stroke = 4});

  final double size;
  final double stroke;

  @override
  State<OnboardingRingProgress> createState() => _OnboardingRingProgressState();
}

class _OnboardingRingProgressState extends State<OnboardingRingProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _spin,
        builder: (context, child) {
          return CustomPaint(
            painter: _RingPainter(
              rotation: _spin.value * 2 * math.pi,
              stroke: widget.stroke,
            ),
            child: child,
          );
        },
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.rotation, required this.stroke});

  final double rotation;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - stroke;
    final paint = Paint()
      ..color = OnboardingTheme.ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    const segments = 3;
    const gap = 0.35;
    final arc = (2 * math.pi / segments) - gap;
    for (var i = 0; i < segments; i++) {
      final start = rotation + i * (2 * math.pi / segments);
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), start, arc, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.rotation != rotation;
}
