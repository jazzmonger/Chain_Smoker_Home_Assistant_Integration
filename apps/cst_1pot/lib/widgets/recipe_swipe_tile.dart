import 'package:flutter/material.dart';

import '../cook_theme.dart';

/// Recipe row that reveals Modify and Delete on a right-to-left swipe.
class RecipeSwipeTile extends StatefulWidget {
  const RecipeSwipeTile({
    super.key,
    required this.child,
    required this.onTap,
    required this.onModify,
    required this.onDelete,
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback onModify;
  final VoidCallback onDelete;

  @override
  State<RecipeSwipeTile> createState() => _RecipeSwipeTileState();
}

class _RecipeSwipeTileState extends State<RecipeSwipeTile> {
  static const _open = -168.0;
  double _dx = 0;

  void _set(double next) {
    final clamped = next.clamp(_open, 0.0);
    if (clamped == _dx) return;
    setState(() => _dx = clamped);
  }

  void _close() => _set(0);

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        // The card takes the full row width, so it covers the actions until swiped.
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: Row(
              children: [
                const Spacer(),
                _Action(
                  label: 'Modify',
                  color: const Color(0xFF3B82F6),
                  onPressed: () {
                    _close();
                    widget.onModify();
                  },
                ),
                _Action(
                  label: 'Delete',
                  color: CookTheme.error,
                  onPressed: () {
                    _close();
                    widget.onDelete();
                  },
                ),
              ],
            ),
          ),
          GestureDetector(
            onHorizontalDragUpdate: (details) => _set(_dx + details.delta.dx),
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity < -250 || _dx < _open / 2) {
                _set(_open);
              } else {
                _close();
              }
            },
            child: Transform.translate(
              offset: Offset(_dx, 0),
              child: Material(
                color: CookTheme.card,
                child: InkWell(
                  onTap: () {
                    if (_dx != 0) {
                      _close();
                      return;
                    }
                    widget.onTap();
                  },
                  child: widget.child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.label,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 84,
      child: Material(
        color: color,
        child: InkWell(
          onTap: onPressed,
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
