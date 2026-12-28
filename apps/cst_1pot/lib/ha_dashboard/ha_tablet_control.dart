import 'package:flutter/material.dart';

import '../all_temps_time_windows.dart';
import '../widgets/all_temps_series_chip.dart';
import '../widgets/recipe_skip_pill.dart';
import 'ha_tablet_graph.dart';
import 'ha_tablet_metrics.dart';
import 'ha_tablet_theme.dart';

class HaTabletProbePillData {
  const HaTabletProbePillData({
    required this.key,
    required this.label,
    required this.tempF,
    required this.color,
    required this.enabled,
    required this.alert,
  });

  final String key;
  final String label;
  final double? tempF;
  final Color color;
  final bool enabled;
  final TempsPillAlert alert;
}

class HaTabletControlView extends StatelessWidget {
  const HaTabletControlView({
    super.key,
    required this.cookSeconds,
    required this.cookTarget,
    required this.igniterOn,
    required this.augerLabel,
    required this.fanOn,
    required this.firepotStatus,
    required this.probes,
    required this.chamberOn,
    required this.setOn,
    required this.fireOn,
    required this.chamberAlert,
    required this.setAlert,
    required this.fireAlert,
    required this.series,
    required this.window,
    required this.elapsedOrigin,
    required this.recipe,
    required this.pushAlertsOn,
    required this.unitsFahrenheit,
    required this.onAddProbe,
    required this.onMenu,
    required this.onToggleProbe,
    required this.onHoldProbe,
    required this.onToggleChamber,
    required this.onToggleSet,
    required this.onToggleFire,
    required this.onHoldChamber,
    required this.onHoldSet,
    required this.onHoldFire,
    required this.onWindow,
    required this.onOpenRecipes,
    required this.onOpenAlerts,
    this.onSkipStep,
  });

  final int cookSeconds;
  final Duration? cookTarget;
  final bool igniterOn;
  final String augerLabel;
  final bool fanOn;
  final String firepotStatus;
  final List<HaTabletProbePillData> probes;
  final bool chamberOn;
  final bool setOn;
  final bool fireOn;
  final TempsPillAlert chamberAlert;
  final TempsPillAlert setAlert;
  final TempsPillAlert fireAlert;
  final List<HaTabletGraphSeries> series;
  final Duration window;
  final DateTime? elapsedOrigin;
  final HaTabletRecipeView recipe;
  final bool pushAlertsOn;
  final bool unitsFahrenheit;
  final VoidCallback onAddProbe;
  final VoidCallback onMenu;
  final ValueChanged<String> onToggleProbe;
  final ValueChanged<String> onHoldProbe;
  final VoidCallback onToggleChamber;
  final VoidCallback onToggleSet;
  final VoidCallback onToggleFire;
  final VoidCallback onHoldChamber;
  final VoidCallback onHoldSet;
  final VoidCallback onHoldFire;
  final ValueChanged<int> onWindow;
  final VoidCallback onOpenRecipes;
  final VoidCallback onOpenAlerts;

  /// Skip pill on the active step. The index is 0-based.
  final ValueChanged<int>? onSkipStep;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _TopBar(
          cookSeconds: cookSeconds,
          cookTarget: cookTarget,
          igniterOn: igniterOn,
          augerLabel: augerLabel,
          fanOn: fanOn,
          firepotStatus: firepotStatus,
          onAddProbe: onAddProbe,
          onMenu: onMenu,
        ),
        const SizedBox(height: 8),
        _ProbeRow(
          probes: probes,
          unitsFahrenheit: unitsFahrenheit,
          onToggle: onToggleProbe,
          onHold: onHoldProbe,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _GraphCard(
                  chamberOn: chamberOn,
                  setOn: setOn,
                  fireOn: fireOn,
                  chamberAlert: chamberAlert,
                  setAlert: setAlert,
                  fireAlert: fireAlert,
                  series: series,
                  window: window,
                  elapsedOrigin: elapsedOrigin,
                  unitsFahrenheit: unitsFahrenheit,
                  onToggleChamber: onToggleChamber,
                  onToggleSet: onToggleSet,
                  onToggleFire: onToggleFire,
                  onHoldChamber: onHoldChamber,
                  onHoldSet: onHoldSet,
                  onHoldFire: onHoldFire,
                  onWindow: onWindow,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: HaTabletTheme.rightWidth,
                child: Column(
                  children: [
                    Expanded(
                      child: _RecipeCard(
                        recipe: recipe,
                        onOpenRecipes: onOpenRecipes,
                        onSkipStep: onSkipStep,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _PushAlertsCard(
                      on: pushAlertsOn,
                      onTap: onOpenAlerts,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.cookSeconds,
    required this.cookTarget,
    required this.igniterOn,
    required this.augerLabel,
    required this.fanOn,
    required this.firepotStatus,
    required this.onAddProbe,
    required this.onMenu,
  });

  final int cookSeconds;
  final Duration? cookTarget;
  final bool igniterOn;
  final String augerLabel;
  final bool fanOn;
  final String firepotStatus;
  final VoidCallback onAddProbe;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final clock = haTabletCookClock(cookSeconds);
    final target = cookTarget == null
        ? null
        : haTabletCookClock(cookTarget!.inSeconds);
    return SizedBox(
      height: 58,
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text(
                  'COOK CLOCK',
                  style: TextStyle(
                    color: HaTabletTheme.muted,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: clock,
                        style: const TextStyle(
                          color: HaTabletTheme.fg,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          height: 1.05,
                        ),
                      ),
                      if (target != null)
                        TextSpan(
                          text: ' / $target',
                          style: const TextStyle(
                            color: HaTabletTheme.muted,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _PlusButton(onTap: onAddProbe),
          const SizedBox(width: 10),
          _HwBox(
            label: 'IGNITER',
            value: igniterOn ? 'ON' : 'OFF',
            color: igniterOn ? HaTabletTheme.fg : HaTabletTheme.muted,
          ),
          const SizedBox(width: 6),
          _HwBox(
            label: 'AUGER',
            value: augerLabel,
            color: HaTabletTheme.gold,
          ),
          const SizedBox(width: 6),
          _HwBox(
            label: 'FAN',
            value: fanOn ? 'ON' : 'OFF',
            color: fanOn ? HaTabletTheme.cyan : HaTabletTheme.muted,
            border: fanOn ? HaTabletTheme.cyan : HaTabletTheme.line,
          ),
          const SizedBox(width: 6),
          _HwBox(
            label: 'FIREPOT',
            value: firepotStatus,
            color: firepotStatus == 'LIT' ? HaTabletTheme.fire : HaTabletTheme.muted,
            border: firepotStatus == 'LIT' ? HaTabletTheme.fire : HaTabletTheme.line,
          ),
          const SizedBox(width: 8),
          IconButton(
            onPressed: onMenu,
            icon: const Icon(Icons.menu, color: HaTabletTheme.fg),
          ),
        ],
      ),
    );
  }
}

class _PlusButton extends StatelessWidget {
  const _PlusButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const ValueKey('tablet-add-probe'),
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: HaTabletTheme.cyan, width: 2),
        ),
        child: const Icon(Icons.add, color: HaTabletTheme.cyan, size: 22),
      ),
    );
  }
}

class _HwBox extends StatelessWidget {
  const _HwBox({
    required this.label,
    required this.value,
    required this.color,
    this.border,
  });

  final String label;
  final String value;
  final Color color;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 72,
      height: 46,
      decoration: BoxDecoration(
        color: HaTabletTheme.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border ?? HaTabletTheme.line),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: HaTabletTheme.muted,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProbeRow extends StatelessWidget {
  const _ProbeRow({
    required this.probes,
    required this.unitsFahrenheit,
    required this.onToggle,
    required this.onHold,
  });

  final List<HaTabletProbePillData> probes;
  final bool unitsFahrenheit;
  final ValueChanged<String> onToggle;
  final ValueChanged<String> onHold;

  @override
  Widget build(BuildContext context) {
    if (probes.isEmpty) {
      return const SizedBox(
        height: 44,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'No probes yet. Use + to add a temperature probe.',
            style: TextStyle(color: HaTabletTheme.muted, fontSize: 12),
          ),
        ),
      );
    }
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: probes.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final p = probes[i];
          return _ProbePill(
            data: p,
            unitsFahrenheit: unitsFahrenheit,
            onTap: () => onToggle(p.key),
            onHold: p.enabled ? () => onHold(p.key) : null,
          );
        },
      ),
    );
  }
}

class _ProbePill extends StatelessWidget {
  const _ProbePill({
    required this.data,
    required this.unitsFahrenheit,
    required this.onTap,
    this.onHold,
  });

  final HaTabletProbePillData data;
  final bool unitsFahrenheit;
  final VoidCallback onTap;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final enabled = data.enabled;
    final border = enabled ? data.color : HaTabletTheme.line;
    final temp = haTabletTempText(data.tempF, unitsFahrenheit);
    return _HoldTarget(
      onTap: onTap,
      onHold: onHold,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Container(
          constraints: const BoxConstraints(minWidth: 118),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: HaTabletTheme.card,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: border, width: enabled ? 1.8 : 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                data.label,
                style: TextStyle(
                  color: enabled ? HaTabletTheme.fg : HaTabletTheme.muted,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              if (data.alert != TempsPillAlert.none) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.notifications,
                  size: 14,
                  color: HaTabletTheme.alarm,
                ),
              ],
              const SizedBox(width: 8),
              Text(
                temp,
                style: TextStyle(
                  color: enabled ? HaTabletTheme.fg : HaTabletTheme.muted,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GraphCard extends StatelessWidget {
  const _GraphCard({
    required this.chamberOn,
    required this.setOn,
    required this.fireOn,
    required this.chamberAlert,
    required this.setAlert,
    required this.fireAlert,
    required this.series,
    required this.window,
    required this.elapsedOrigin,
    required this.unitsFahrenheit,
    required this.onToggleChamber,
    required this.onToggleSet,
    required this.onToggleFire,
    required this.onHoldChamber,
    required this.onHoldSet,
    required this.onHoldFire,
    required this.onWindow,
  });

  final bool chamberOn;
  final bool setOn;
  final bool fireOn;
  final TempsPillAlert chamberAlert;
  final TempsPillAlert setAlert;
  final TempsPillAlert fireAlert;
  final List<HaTabletGraphSeries> series;
  final Duration window;
  final DateTime? elapsedOrigin;
  final bool unitsFahrenheit;
  final VoidCallback onToggleChamber;
  final VoidCallback onToggleSet;
  final VoidCallback onToggleFire;
  final VoidCallback onHoldChamber;
  final VoidCallback onHoldSet;
  final VoidCallback onHoldFire;
  final ValueChanged<int> onWindow;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: HaTabletTheme.cardBox(),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        children: [
          Row(
            children: [
              const Text(
                'CHAMBER & PROBES',
                style: TextStyle(
                  color: HaTabletTheme.gold,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(width: 10),
              _SeriesChip(
                label: 'Chamber',
                color: HaTabletTheme.gold,
                enabled: chamberOn,
                alert: chamberAlert,
                onTap: onToggleChamber,
                onHold: chamberOn ? onHoldChamber : null,
              ),
              const SizedBox(width: 6),
              _SeriesChip(
                label: 'Set',
                color: HaTabletTheme.setGray,
                enabled: setOn,
                alert: setAlert,
                onTap: onToggleSet,
                onHold: setOn ? onHoldSet : null,
              ),
              const SizedBox(width: 6),
              _SeriesChip(
                label: 'Fire',
                color: HaTabletTheme.fire,
                enabled: fireOn,
                alert: fireAlert,
                onTap: onToggleFire,
                onHold: fireOn ? onHoldFire : null,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: HaTabletGraph(
              key: const ValueKey('control-temp-graph'),
              series: series,
              window: window,
              elapsedOrigin: elapsedOrigin,
              unitsFahrenheit: unitsFahrenheit,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < AllTempsTimeWindows.labels.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                _WindowPill(
                  label: AllTempsTimeWindows.labels[i],
                  selected: window == AllTempsTimeWindows.durations[i],
                  onTap: () => onWindow(i),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _SeriesChip extends StatelessWidget {
  const _SeriesChip({
    required this.label,
    required this.color,
    required this.enabled,
    required this.alert,
    required this.onTap,
    this.onHold,
  });

  final String label;
  final Color color;
  final bool enabled;
  final TempsPillAlert alert;
  final VoidCallback onTap;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    return _HoldTarget(
      onTap: onTap,
      onHold: onHold,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: enabled ? color : HaTabletTheme.line),
          ),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 3,
                color: color,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: enabled ? HaTabletTheme.fg : HaTabletTheme.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (alert != TempsPillAlert.none) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.notifications,
                  size: 12,
                  color: HaTabletTheme.alarm,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WindowPill extends StatelessWidget {
  const _WindowPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? HaTabletTheme.cyan : HaTabletTheme.line,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? HaTabletTheme.cyan : HaTabletTheme.muted,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _RecipeCard extends StatelessWidget {
  const _RecipeCard({
    required this.recipe,
    required this.onOpenRecipes,
    this.onSkipStep,
  });

  final HaTabletRecipeView recipe;
  final VoidCallback onOpenRecipes;
  final ValueChanged<int>? onSkipStep;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: HaTabletTheme.cardBox(),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            recipe.title,
            style: const TextStyle(
              color: HaTabletTheme.fg,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            recipe.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: HaTabletTheme.muted,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 10),
          if (recipe.idle)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Start a recipe from the Recipes tab.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: HaTabletTheme.muted, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: onOpenRecipes,
                      child: const Text('Open Recipes'),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: recipe.steps.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _StepCard(
                  step: recipe.steps[i],
                  onSkip: onSkipStep == null ||
                          recipe.steps[i].status != 'active'
                      ? null
                      : () => onSkipStep!(i),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({required this.step, this.onSkip});
  final HaTabletRecipeStep step;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final active = step.status == 'active';
    final done = step.status == 'done';
    final card = Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: HaTabletTheme.cardAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: active ? HaTabletTheme.cyan : HaTabletTheme.line,
          width: active ? 1.6 : 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (done)
            const Icon(Icons.check_circle, color: HaTabletTheme.done, size: 20)
          else
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: active ? HaTabletTheme.cyan : HaTabletTheme.muted,
                ),
              ),
              child: Text(
                '${step.index}',
                style: TextStyle(
                  color: active ? HaTabletTheme.cyan : HaTabletTheme.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  step.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: HaTabletTheme.fg,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (step.detail.isNotEmpty)
                  Text(
                    step.detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: HaTabletTheme.muted,
                      fontSize: 11,
                      height: 1.25,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (step.probeText.isNotEmpty)
                Text(
                  step.probeText,
                  style: const TextStyle(
                    color: HaTabletTheme.fg,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                )
              else
                Text(
                  done
                      ? 'DONE'
                      : (step.pendingSkip
                          ? 'SKIP'
                          : (active ? 'ACTIVE' : '')),
                  style: TextStyle(
                    color: done ? HaTabletTheme.done : HaTabletTheme.cyan,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              if (active && step.probeText.isNotEmpty) ...[
                const SizedBox(height: 2),
                const Text(
                  'ACTIVE',
                  style: TextStyle(
                    color: HaTabletTheme.cyan,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              if (active && step.remainingS >= 0)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    haTabletStepCountdown(step.remainingS),
                    style: const TextStyle(
                      color: HaTabletTheme.cyan,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              if (active && onSkip != null) ...[
                const SizedBox(height: 6),
                RecipeSkipPill(onPressed: onSkip!),
              ],
            ],
          ),
        ],
      ),
    );
    return card;
  }
}

class _HoldTarget extends StatefulWidget {
  const _HoldTarget({
    required this.child,
    required this.onTap,
    this.onHold,
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onHold;

  @override
  State<_HoldTarget> createState() => _HoldTargetState();
}

class _HoldTargetState extends State<_HoldTarget> {
  bool _held = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_held) {
          _held = false;
          return;
        }
        widget.onTap();
      },
      onLongPress: widget.onHold == null
          ? null
          : () {
              _held = true;
              widget.onHold!();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _held = false;
              });
            },
      child: widget.child,
    );
  }
}

class _PushAlertsCard extends StatelessWidget {
  const _PushAlertsCard({required this.on, required this.onTap});
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: HaTabletTheme.cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.notifications,
                  size: 16,
                  color: on ? HaTabletTheme.alarm : HaTabletTheme.muted,
                ),
                const SizedBox(width: 6),
                Text(
                  on ? 'PUSH ALERTS ON' : 'PUSH ALERTS OFF',
                  style: TextStyle(
                    color: on ? HaTabletTheme.fg : HaTabletTheme.muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Recipe milestones notify your phone automatically',
              style: TextStyle(color: HaTabletTheme.muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
