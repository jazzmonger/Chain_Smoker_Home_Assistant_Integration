import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../phone_text_scale.dart';
import '../temp_units.dart';
import '../widgets/all_temps_series_chip.dart';
import '../widgets/all_temps_series_menu.dart';
import 'onboarding/chain_smoker_logo.dart';

/// One reading on the Temps list.
class TempsListEntry {
  const TempsListEntry({
    required this.name,
    required this.color,
    required this.enabled,
    required this.onTap,
    required this.onLongPress,
    this.tempF,
    this.setF,
    this.targetF,
    this.alert = TempsPillAlert.none,
    this.noProbe = false,
    this.chamberBar = false,
    this.integration = false,
  });

  final String name;
  final double? tempF;
  final double? setF;
  final double? targetF;
  final Color color;
  final bool enabled;
  final bool noProbe;
  final bool chamberBar;
  final bool integration;
  final TempsPillAlert alert;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
}

/// All Temps as a reading list. Same series the graph chips show.
class TempsListView extends StatelessWidget {
  const TempsListView({
    super.key,
    required this.entries,
    required this.unitsFahrenheit,
    required this.plusOpen,
    required this.onPlus,
    this.cookStartedAt,
  });

  final List<TempsListEntry> entries;
  final bool unitsFahrenheit;
  final DateTime? cookStartedAt;
  final bool plusOpen;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    // iPhone Standard is the packed row size. Android's wider-phone scale
    // stretches every line and opens the list up.
    final scale = PhoneTextScale.iosStandard * PhoneFontSize.instance.step;
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
      ),
      child: _list(),
    );
  }

  Widget _list() {
    final cook = _cookTime(cookStartedAt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: SizedBox(
            height: 52,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: ChainSmokerLogo(height: 36),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'All Temps',
                      style: TextStyle(
                        color: CookTheme.fg,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (cook != null)
                      Text(
                        cook,
                        style: TextStyle(
                          color: CookTheme.muted,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: AllTempsSeriesMenuButton(
                    open: plusOpen,
                    onPressed: onPlus,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: _rows(),
          ),
        ),
      ],
    );
  }

  List<Widget> _rows() {
    final out = <Widget>[];
    var integrationShown = false;
    for (final row in entries) {
      if (row.integration && !integrationShown) {
        integrationShown = true;
        out.add(_integrationHeader());
      }
      out.add(
        _TempsListRow(entry: row, unitsFahrenheit: unitsFahrenheit),
      );
    }
    return out;
  }

  Widget _integrationHeader() {
    Widget line() => Expanded(
          child: Divider(color: CookTheme.muted.withValues(alpha: 0.45), height: 1),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Row(
        children: [
          line(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              'Integration Probes',
              style: TextStyle(color: CookTheme.muted, fontSize: 13),
            ),
          ),
          line(),
        ],
      ),
    );
  }
}

class _TempsListRow extends StatelessWidget {
  const _TempsListRow({
    required this.entry,
    required this.unitsFahrenheit,
  });

  final TempsListEntry entry;
  final bool unitsFahrenheit;

  @override
  Widget build(BuildContext context) {
    final on = entry.enabled;
    final ink = on ? CookTheme.fg : CookTheme.muted;
    final reading = entry.noProbe
        ? 'No Probe'
        : _degrees(entry.tempF, unitsFahrenheit);
    final showBell = entry.alert != TempsPillAlert.none;
    return InkWell(
      onTap: entry.onTap,
      onLongPress: entry.onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: on ? entry.color : entry.color.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (entry.chamberBar)
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      width: 72,
                      height: 3,
                      color: on ? entry.color : entry.color.withValues(alpha: 0.35),
                    ),
                ],
              ),
            ),
            if (entry.setF != null)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(
                  'Set ${_degrees(entry.setF, unitsFahrenheit)}',
                  style: TextStyle(color: CookTheme.muted, fontSize: 13),
                ),
              ),
            if (showBell) ...[
              const Icon(Icons.notifications, size: 16, color: Color(0xFFEF4444)),
              if (entry.targetF != null) ...[
                const SizedBox(width: 4),
                Text(
                  'Target ${_degrees(entry.targetF, unitsFahrenheit)}',
                  style: TextStyle(color: CookTheme.muted, fontSize: 13),
                ),
              ],
              const SizedBox(width: 8),
            ],
            Text(
              reading,
              style: TextStyle(
                color: entry.noProbe ? CookTheme.muted : ink,
                fontSize: entry.noProbe ? 15 : 22,
                fontWeight: entry.noProbe ? FontWeight.w500 : FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _degrees(double? tempF, bool unitsFahrenheit) {
  if (tempF == null || !tempF.isFinite) return '--';
  return '${TempUnits.format(tempF, unitsFahrenheit, includeUnit: false)}\u00B0';
}

String? _cookTime(DateTime? start) {
  if (start == null) return null;
  final elapsed = DateTime.now().difference(start);
  if (elapsed.isNegative) return null;
  final hours = elapsed.inHours;
  final minutes = elapsed.inMinutes.remainder(60);
  if (hours > 0) return 'Cook time $hours h $minutes min';
  return 'Cook time $minutes min';
}
