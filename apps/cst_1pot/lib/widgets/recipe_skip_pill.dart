import 'package:flutter/material.dart';

/// Compact Skip control for the bottom-right of the active recipe step.
class RecipeSkipPill extends StatelessWidget {
  const RecipeSkipPill({
    super.key,
    required this.onPressed,
    this.foreground = const Color(0xFF2EE6F0),
  });

  final VoidCallback onPressed;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('recipe-step-skip-pill'),
        onTap: onPressed,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: foreground),
          ),
          child: Text(
            'Skip',
            style: TextStyle(
              color: foreground,
              fontSize: 10,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
