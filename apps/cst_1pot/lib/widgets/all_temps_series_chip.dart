import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../temp_units.dart';

/// Bell on a Temps pill that has an Alert-at temperature.
enum TempsPillAlert {
  /// No alert on this series.
  none,

  /// Alert is on. The reading has not reached it.
  armed,

  /// The reading has reached the alert and has not dropped back.
  reached,
}

/// Toggle chip for one All Temps series (chamber, probe, or set).
class AllTempsSeriesChip extends StatelessWidget {
  const AllTempsSeriesChip({
    super.key,
    required this.label,
    required this.tempF,
    required this.color,
    required this.enabled,
    required this.onToggle,
    this.onLongPress,
    this.showCheck = true,
    /// Name on top, temperature below (integration probes).
    this.stacked = false,
    /// Left, middle, right. Null is an open slot.
    this.barSlots = const [],
    /// Packed from the left when [barSlots] is empty.
    this.barColors = const [],
    this.alert = TempsPillAlert.none,
  });

  final String label;
  final double? tempF;

  /// Graph line color. Also the pill outline.
  final Color color;
  final bool enabled;
  final VoidCallback onToggle;
  final VoidCallback? onLongPress;
  final bool showCheck;
  final bool stacked;
  final List<Color?> barSlots;
  final List<Color> barColors;
  final TempsPillAlert alert;

  static const _pillDisabledLabel = Color(0xFF52525B);
  static const _alertColor = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context) {
    final border = enabled ? color : CookTheme.muted.withValues(alpha: 0.35);
    final tempText = tempF == null
        ? '--'
        : TempUnits.format(tempF!, true, includeUnit: false);
    final name = label.trim().isEmpty ? 'Probe' : label.trim();

    final slots = _barSlots();
    final edge = enabled ? 1.5 : 1.0;
    final bell = alert != TempsPillAlert.none;
    return Material(
      color: CookTheme.card,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onToggle,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _overline(slots),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: border, width: edge),
                  right: BorderSide(color: border, width: edge),
                  bottom: BorderSide(color: border, width: edge),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  bell ? 2 : (stacked ? 4 : 8),
                  stacked ? 3 : 4,
                  bell ? 4 : (stacked ? 4 : 8),
                  stacked ? 4 : 5,
                ),
                child: stacked
                    ? _stackedBody(name, tempText)
                    : _rowBody(name, tempText),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Color?> _barSlots() {
    final out = List<Color?>.filled(3, null);
    if (barSlots.isNotEmpty) {
      for (var i = 0; i < barSlots.length && i < 3; i++) {
        out[i] = barSlots[i];
      }
      return out;
    }
    final src = barColors.isEmpty ? <Color>[color] : barColors;
    for (var i = 0; i < src.length && i < 3; i++) {
      out[i] = src[i];
    }
    return out;
  }

  Widget _overline(List<Color?> slots) {
    return SizedBox(
      height: 8,
      width: double.infinity,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in slots)
            Expanded(
              child: c == null
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: CookTheme.muted.withValues(alpha: 0.85),
                        ),
                      ),
                    )
                  : ColoredBox(
                      color: enabled ? c : c.withValues(alpha: 0.35),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _alertBell() {
    if (alert == TempsPillAlert.none) return const SizedBox.shrink();
    final reached = alert == TempsPillAlert.reached;
    final color = enabled ? _alertColor : _alertColor.withValues(alpha: 0.45);
    return Semantics(
      label: reached ? 'Alert reached' : 'Alert set',
        child: Icon(
        Icons.notifications,
        size: 16,
        color: color,
        shadows: const [
          Shadow(color: Color(0xCCEF4444), blurRadius: 8),
        ],
      ),
    );
  }

  Widget _stackedBody(String name, String tempText) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (alert != TempsPillAlert.none) ...[
              _alertBell(),
              const SizedBox(width: 1),
            ],
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: enabled ? CookTheme.fg : _pillDisabledLabel,
                  fontSize: alert == TempsPillAlert.none ? 9 : 8,
                  fontWeight: FontWeight.w600,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          tempText,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: enabled ? color : CookTheme.muted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
      ],
    );
  }

  Widget _rowBody(String name, String tempText) {
    return Row(
      children: [
        if (showCheck)
          Icon(
            enabled ? Icons.check_box : Icons.check_box_outline_blank,
            size: 16,
            color: enabled ? color : CookTheme.muted,
          ),
        if (showCheck) const SizedBox(width: 4),
        if (alert != TempsPillAlert.none) ...[
          _alertBell(),
          const SizedBox(width: 2),
        ],
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: enabled ? CookTheme.fg : _pillDisabledLabel,
              fontSize: alert == TempsPillAlert.none ? 11 : 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Text(
          tempText,
          style: TextStyle(
            color: enabled ? color : CookTheme.muted,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
