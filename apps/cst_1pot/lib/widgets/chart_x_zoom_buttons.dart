import 'package:flutter/material.dart';

/// Vertical +/- controls for X-axis time zoom (Y stays autoscale).
class ChartXZoomButtons extends StatelessWidget {
  const ChartXZoomButtons({
    super.key,
    required this.onZoomIn,
    required this.onZoomOut,
    this.enabled = true,
    this.borderColor = const Color(0xFFEF4444),
  });

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final bool enabled;
  final Color borderColor;

  static const _btnSize = 28.0;
  static const _columnWidth = 32.0;
  static const _gap = 6.0;

  static const columnWidth = _columnWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _columnWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _btn('+', onZoomIn),
          const SizedBox(height: _gap),
          _btn('-', onZoomOut),
        ],
      ),
    );
  }

  Widget _btn(String label, VoidCallback onTap) {
    return SizedBox(
      width: _columnWidth,
      height: 44,
      child: Center(
        child: Material(
          color: const Color(0xFF181B21),
          borderRadius: BorderRadius.circular(5),
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              width: _btnSize,
              height: _btnSize,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: borderColor, width: 1.5),
                ),
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: enabled
                          ? const Color(0xFFFAFAFA)
                          : const Color(0xFF52525B),
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
