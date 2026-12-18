import 'package:flutter/material.dart';

import '../cook_theme.dart';

/// One line, same shape as the Chamber pill on the Temps screen.
class RecipeTextPill extends StatelessWidget {
  const RecipeTextPill({
    super.key,
    required this.label,
    required this.onPressed,
    this.large = false,
    this.fill = false,
    this.cancel = false,
    this.accent,
  });

  final String label;
  final VoidCallback? onPressed;

  /// Start is larger than the one-line Load pill.
  final bool large;

  /// Stretch to the parent width and center the label. Used for the
  /// equal Start / Modify / Delete row.
  final bool fill;

  /// Running recipe. Pink so it is not a second yellow next to Start.
  final bool cancel;

  /// Border color. Suspend is blue. Resume is cyan. Cancel stays pink.
  final Color? accent;

  static const _yellow = Color(0xFFEAB308);

  @override
  Widget build(BuildContext context) {
    final on = onPressed != null;
    final accent = this.accent ?? (cancel ? CookTheme.error : _yellow);
    return Material(
      color: accent.withValues(alpha: on ? 0.12 : 0.05),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: fill ? double.infinity : null,
          alignment: fill ? Alignment.center : null,
          padding: EdgeInsets.symmetric(
            horizontal: large ? 16 : 8,
            vertical: large ? 11 : 6,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: on ? accent : CookTheme.muted.withValues(alpha: 0.35),
              width: large ? 2 : 1.5,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: on ? CookTheme.fg : CookTheme.muted,
              fontSize: large ? 17 : 13,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}
