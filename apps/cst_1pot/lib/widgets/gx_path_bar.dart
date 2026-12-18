import 'package:flutter/material.dart';

import '../more_ui.dart';

/// Victron GX gui-v2 breadcrumb bar (Breadcrumbs.qml + StatusBar_Landscape.qml).
class GxPathBar extends StatelessWidget {
  const GxPathBar({
    super.key,
    required this.path,
    required this.canPop,
    required this.onBack,
    required this.onCrumb,
  });

  final List<String> path;
  final bool canPop;
  final VoidCallback onBack;
  final ValueChanged<int> onCrumb;

  List<Widget> _buildCrumbs() {
    if (path.isEmpty) return const [];
    final last = path.length - 1;
    final out = <Widget>[];
    for (var i = 0; i < path.length; i++) {
      if (i > 0) out.add(const SizedBox(width: MoreUi.crumbChipGap));
      out.add(
        GxCrumbChip(
          label: path[i],
          active: i == last,
          onTap: i < last ? () => onCrumb(i) : null,
        ),
      );
    }
    return out;
  }

  double get _barHeight {
    if (path.isNotEmpty) return MoreUi.crumbBarHeight;
    if (canPop) return MoreUi.crumbBarBackOnlyHeight;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final h = _barHeight;
    if (h <= 0) return const SizedBox.shrink();
    return ColoredBox(
      color: MoreUi.bg,
      child: SizedBox(
        height: h,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            MoreUi.crumbLeftPad,
            MoreUi.crumbTopMargin,
            8,
            MoreUi.crumbTopMargin,
          ),
          child: Row(
            children: [
              if (canPop) ...[
                _GxBackButton(onTap: onBack),
                const SizedBox(width: MoreUi.crumbBackGap),
              ],
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.zero,
                  clipBehavior: Clip.none,
                  children: _buildCrumbs(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GxBackButton extends StatelessWidget {
  const _GxBackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: const SizedBox(
        width: MoreUi.crumbBackSize,
        height: MoreUi.crumbHeight,
        child: Center(
          child: SizedBox(
            width: MoreUi.crumbBackSize,
            height: MoreUi.crumbBackSize,
            child: CustomPaint(painter: _GxBackPainter()),
          ),
        ),
      ),
    );
  }
}

class GxCrumbChip extends StatelessWidget {
  const GxCrumbChip({
    super.key,
    required this.label,
    required this.active,
    this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? MoreUi.crumbBlue : MoreUi.crumbNavy;
    final style = MoreUi.crumbStyle;
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final width = MoreUi.crumbLhs +
        MoreUi.crumbHPad +
        painter.width +
        MoreUi.crumbHPad +
        MoreUi.crumbRhs;
    final flatLeft = MoreUi.crumbLhs;
    final flatWidth = width - MoreUi.crumbLhs - MoreUi.crumbRhs;
    final textLeft = flatLeft + (flatWidth - painter.width) / 2;
    final textTop = (MoreUi.crumbHeight - painter.height) / 2;
    final chip = CustomPaint(
      painter: _GxCrumbPainter(color: color),
      child: SizedBox(
        width: width,
        height: MoreUi.crumbHeight,
        child: Stack(
          children: [
            Positioned(
              left: textLeft,
              top: textTop,
              child: Text(label, maxLines: 1, style: style),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, child: chip);
  }
}

class _GxCrumbPainter extends CustomPainter {
  const _GxCrumbPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..color = color
      ..style = PaintingStyle.fill;
    final midW = size.width - MoreUi.crumbLhs - MoreUi.crumbRhs;
    final path = Path()..addPath(_lhsPath(), Offset.zero);
    if (midW > 0) {
      path.addRect(Rect.fromLTWH(MoreUi.crumbLhs, 0, midW, MoreUi.crumbHeight));
    }
    path.addPath(_rhsPath(), Offset(size.width - MoreUi.crumbRhs, 0));
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _GxCrumbPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _GxBackPainter extends CustomPainter {
  const _GxBackPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..isAntiAlias = true
      ..color = MoreUi.crumbBlue
      ..style = PaintingStyle.fill;
    canvas.drawPath(_backPath(), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Victron `images/breadcrumb_lhs.svg` (7x38).
Path _lhsPath() {
  final p = Path()..moveTo(3.00237, 0);
  p.cubicTo(0.738945, 0, -0.708266, 3.05703, 0.356873, 5.58823);
  p.lineTo(5.2481, 17.2118);
  p.cubicTo(5.71841, 18.3294, 5.71841, 19.6706, 5.2481, 20.7882);
  p.lineTo(0.356874, 32.4118);
  p.cubicTo(-0.708266, 34.943, 0.738944, 38, 3.00237, 38);
  p.lineTo(7, 38);
  p.lineTo(7, 0);
  p.close();
  return p;
}

/// Victron `images/breadcrumb_rhs.svg` (10x38).
Path _rhsPath() {
  final p = Path()
    ..moveTo(0, 0)
    ..lineTo(0, 38)
    ..lineTo(0.20833, 38);
  p.cubicTo(1.36244, 38, 2.42258, 37.2265, 2.96569, 35.9882);
  p.lineTo(9.63235, 20.7882);
  p.cubicTo(10.1226, 19.6706, 10.1226, 18.3294, 9.63235, 17.2118);
  p.lineTo(2.96569, 2.01176);
  p.cubicTo(2.42258, 0.773483, 1.36244, 0, 0.20833, 0);
  p.close();
  return p;
}

/// Victron `images/icon_back_32.svg`.
Path _backPath() {
  final p = Path()..moveTo(19, 2.58586);
  p.cubicTo(19.3905, 2.19534, 20.0237, 2.19534, 20.4142, 2.58586);
  p.cubicTo(20.8047, 2.97639, 20.8047, 3.60955, 20.4142, 4.00008);
  p.lineTo(8.41421, 16.0001);
  p.lineTo(20.5, 28.0858);
  p.cubicTo(20.8905, 28.4763, 20.8905, 29.1095, 20.5, 29.5);
  p.cubicTo(20.1094, 29.8905, 19.4763, 29.8905, 19.0857, 29.5);
  p.lineTo(6.29289, 16.7072);
  p.cubicTo(6, 16.4143, 5.92678, 15.985, 6.07322, 15.6238);
  p.cubicTo(6.12204, 15.5034, 6.19526, 15.3906, 6.29289, 15.293);
  p.close();
  return p;
}
