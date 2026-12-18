import 'package:flutter/material.dart';

import '../link_capabilities.dart';

/// Fixed 390x760 phone-design canvas, scaled with [FittedBox] (portrait only).
class EmbedScaledBody extends StatelessWidget {
  const EmbedScaledBody({
    super.key,
    required this.child,
    this.designWidth = 390,
    this.designHeight = 760,
  });

  final Widget child;
  final double designWidth;
  final double designHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Center(
          child: FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: designWidth,
              height: designHeight,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: Size(designWidth, designHeight),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// HA embed tabs that fill the iframe (Temps, Recipes, Settings, Tuning).
class EmbedResponsiveBody extends StatelessWidget {
  const EmbedResponsiveBody({
    super.key,
    required this.child,
    this.maxContentWidth = 900,
  });

  final Widget child;
  final double maxContentWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth <= maxContentWidth
            ? constraints.maxWidth
            : maxContentWidth;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: w,
            height: constraints.maxHeight,
            child: child,
          ),
        );
      },
    );
  }
}

abstract final class EmbedLayout {
  static Widget wrap({
    required bool embedded,
    required int tabIndex,
    required Widget child,
  }) {
    if (!embedded) return child;
    if (tabIndex == 0) {
      return EmbedScaledBody(child: child);
    }
    if (tabIndex == 1) {
      // Temps fills whatever the HA viewport is: tiles and chart.
      return EmbedResponsiveBody(
        maxContentWidth: double.infinity,
        child: child,
      );
    }
    return EmbedResponsiveBody(child: child);
  }
}