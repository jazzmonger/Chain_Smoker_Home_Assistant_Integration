import 'package:flutter/material.dart';

/// Display-style iOS pill switch.
class CstIosSwitch extends StatelessWidget {
  const CstIosSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.activeColor,
    this.enabled = true,
    this.dimmed = false,
  });

  static const double width = 76;
  static const double height = 38;
  static const double inset = 3;
  static const Color offTrack = Color(0xFF3F3F46);

  final bool value;
  final ValueChanged<bool> onChanged;
  final Color activeColor;
  final bool enabled;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final knob = height - inset * 2;
    return Semantics(
      button: true,
      enabled: enabled,
      toggled: value,
      child: Opacity(
        opacity: dimmed ? 0.5 : 1,
        child: GestureDetector(
          onTap: enabled ? () => onChanged(!value) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            width: width,
            height: height,
            padding: const EdgeInsets.all(inset),
            decoration: BoxDecoration(
              color: value ? activeColor : offTrack,
              borderRadius: BorderRadius.circular(height / 2),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: knob,
                height: knob,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFFFFF),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
