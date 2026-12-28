import 'package:flutter/material.dart';

import '../widgets/onboarding/chain_smoker_logo.dart';
import 'ha_tablet_gauge.dart';
import 'ha_tablet_metrics.dart';
import 'ha_tablet_theme.dart';

class HaTabletLeftPanel extends StatelessWidget {
  const HaTabletLeftPanel({
    super.key,
    required this.smokerName,
    required this.connected,
    required this.offOn,
    required this.heatOn,
    required this.smokeOn,
    required this.controlsEnabled,
    required this.chamberF,
    required this.firepotF,
    required this.setpointF,
    required this.unitsFahrenheit,
    required this.fanOn,
    required this.augerOn,
    required this.ignOn,
    required this.cloudOn,
    required this.bleOn,
    required this.wifiOn,
    required this.pelletPct,
    required this.recipeLine,
    required this.tabIndex,
    required this.showTuning,
    required this.onOff,
    required this.onHeat,
    required this.onSmoke,
    required this.onMinus,
    required this.onPlus,
    required this.onSelectTab,
    this.smokePill,
    this.onSmokePill,
  });

  final String smokerName;
  final bool connected;
  final bool offOn;
  final bool heatOn;
  final bool smokeOn;
  final bool controlsEnabled;
  final double? chamberF;
  final double? firepotF;
  final double setpointF;
  final bool unitsFahrenheit;
  final bool fanOn;
  final bool augerOn;
  final bool ignOn;
  final bool cloudOn;
  final bool bleOn;
  final bool wifiOn;
  final double? pelletPct;
  final String recipeLine;
  final int tabIndex;
  final bool showTuning;
  final VoidCallback onOff;
  final VoidCallback onHeat;
  final VoidCallback onSmoke;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final ValueChanged<int> onSelectTab;
  final int? smokePill;
  final ValueChanged<int>? onSmokePill;

  @override
  Widget build(BuildContext context) {
    final pellet = pelletPct == null ? '--' : '${pelletPct!.round()}%';
    final fill = ((pelletPct ?? 0) / 100).clamp(0.0, 1.0);
    return Container(
      width: HaTabletTheme.leftWidth,
      decoration: HaTabletTheme.cardBox(radius: 22),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        children: [
          const ChainSmokerLogo(height: 78),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: smokerName,
                  style: const TextStyle(
                    color: HaTabletTheme.fg,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const TextSpan(text: '  '),
                TextSpan(
                  text: connected ? 'CONNECTED' : 'OFFLINE',
                  style: TextStyle(
                    color: connected
                        ? HaTabletTheme.connected
                        : HaTabletTheme.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _ModePill(
                label: 'OFF',
                selected: offOn,
                enabled: controlsEnabled,
                onTap: onOff,
              ),
              const SizedBox(width: 6),
              _ModePill(
                label: 'Heat',
                selected: heatOn,
                enabled: controlsEnabled,
                onTap: onHeat,
                filled: true,
              ),
              const SizedBox(width: 6),
              _ModePill(
                label: 'Smoke',
                selected: smokeOn,
                enabled: controlsEnabled,
                onTap: onSmoke,
              ),
            ],
          ),
          const SizedBox(height: 8),
          HaTabletGauge(
            chamberF: chamberF,
            firepotF: firepotF,
            setpointF: smokeOn ? (chamberF ?? setpointF) : setpointF,
            unitsFahrenheit: unitsFahrenheit,
            fanOn: fanOn,
            augerOn: augerOn,
            ignOn: ignOn,
            cloudOn: cloudOn,
            bleOn: bleOn,
            wifiOn: wifiOn,
          ),
          const SizedBox(height: 8),
          if (smokeOn)
            _SmokeLevelRow(
              selected: smokePill,
              enabled: controlsEnabled,
              onTap: onSmokePill,
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _RoundBtn(
                  icon: Icons.remove,
                  enabled: controlsEnabled,
                  onTap: onMinus,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    haTabletTempWithUnit(setpointF, unitsFahrenheit),
                    style: const TextStyle(
                      color: HaTabletTheme.fg,
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _RoundBtn(
                  icon: Icons.add,
                  enabled: controlsEnabled,
                  onTap: onPlus,
                ),
              ],
            ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: HaTabletTheme.cardAlt,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HaTabletTheme.line),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.filter_alt_outlined,
                      size: 16,
                      color: HaTabletTheme.cyan,
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      'PELLET LEVEL',
                      style: TextStyle(
                        color: HaTabletTheme.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      pellet,
                      style: const TextStyle(
                        color: HaTabletTheme.fg,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: SizedBox(
                    height: 8,
                    child: Stack(
                      children: [
                        Container(color: const Color(0xFF24303A)),
                        FractionallySizedBox(
                          widthFactor: pelletPct == null ? 0 : fill,
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  HaTabletTheme.pelletStart,
                                  HaTabletTheme.pelletEnd,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          Text(
            recipeLine,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: HaTabletTheme.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          const Divider(color: HaTabletTheme.line, height: 1),
          const SizedBox(height: 6),
          Row(
            children: [
              _NavItem(
                icon: Icons.grid_view_rounded,
                label: 'Control',
                selected: tabIndex == 0,
                onTap: () => onSelectTab(0),
              ),
              _NavItem(
                icon: Icons.show_chart,
                label: 'Temps',
                selected: tabIndex == 1,
                onTap: () => onSelectTab(1),
              ),
              _NavItem(
                icon: Icons.menu_book_outlined,
                label: 'Recipes',
                selected: tabIndex == 2,
                onTap: () => onSelectTab(2),
              ),
              _NavItem(
                icon: Icons.settings_outlined,
                label: 'Settings',
                selected: tabIndex == 3,
                onTap: () => onSelectTab(3),
              ),
              if (showTuning)
                _NavItem(
                  icon: Icons.science_outlined,
                  label: 'Tuning',
                  selected: tabIndex == 4,
                  onTap: () => onSelectTab(4),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SmokeLevelRow extends StatelessWidget {
  const _SmokeLevelRow({
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final int? selected;
  final bool enabled;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 1; i <= 5; i++) ...[
          if (i > 1) const SizedBox(width: 6),
          Expanded(
            child: Semantics(
              button: true,
              label: 'Smoke level $i',
              selected: selected == i,
              child: KeyedSubtree(
                key: ValueKey<String>('smoke-level-$i'),
                child: Material(
                  color: selected == i ? HaTabletTheme.cyan : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: enabled && onTap != null ? () => onTap!(i) : null,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected == i
                              ? HaTabletTheme.cyan
                              : HaTabletTheme.line,
                        ),
                      ),
                      child: Text(
                        '$i',
                        style: TextStyle(
                          color: selected == i
                              ? HaTabletTheme.bg
                              : HaTabletTheme.fg,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final on = selected;
    return Expanded(
      child: Material(
        color: on && filled ? HaTabletTheme.heat : Colors.transparent,
        borderRadius: BorderRadius.circular(99),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(99),
          child: Container(
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: on ? HaTabletTheme.cyan : HaTabletTheme.line,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: on && filled
                    ? const Color(0xFF062226)
                    : (on ? HaTabletTheme.cyan : HaTabletTheme.muted),
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundBtn extends StatelessWidget {
  const _RoundBtn({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled ? onTap : null,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: HaTabletTheme.cyan, width: 1.6),
          ),
          child: Icon(icon, color: HaTabletTheme.cyan),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? HaTabletTheme.cyan : HaTabletTheme.muted;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
