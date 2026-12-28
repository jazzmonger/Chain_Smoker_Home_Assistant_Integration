import 'package:flutter/material.dart';

import '../models/device_state.dart';
import '../portal_api.dart';
import '../temp_units.dart';

/// Layout and display helpers for the HA tablet dashboard.
abstract final class HaTabletLayout {
  /// iPad landscape and desktop HA views. Narrower embeds keep the phone cook UI.
  static const minWidth = 900.0;

  static bool useTablet(Size size) =>
      size.width >= minWidth && size.shortestSide >= 500;
}

class HaTabletRecipeStep {
  const HaTabletRecipeStep({
    required this.index,
    required this.title,
    required this.detail,
    required this.status,
  });

  final int index;
  final String title;
  final String detail;

  /// `done`, `active`, or `pending`.
  final String status;
}

class HaTabletRecipeView {
  const HaTabletRecipeView({
    required this.title,
    required this.subtitle,
    required this.steps,
    required this.idle,
  });

  final String title;
  final String subtitle;
  final List<HaTabletRecipeStep> steps;
  final bool idle;
}

/// `15:38` from cook seconds. Hours are not zero-padded when under 10.
String haTabletCookClock(int seconds) {
  var s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  return '$h:${m.toString().padLeft(2, '0')}';
}

String haTabletTempText(double? tempF, bool unitsFahrenheit) {
  if (tempF == null || !tempF.isFinite) return '--';
  return TempUnits.format(tempF, unitsFahrenheit, includeUnit: false);
}

String haTabletTempWithUnit(double? tempF, bool unitsFahrenheit) {
  if (tempF == null || !tempF.isFinite) return '--';
  return '${haTabletTempText(tempF, unitsFahrenheit)}${TempUnits.suffix(unitsFahrenheit)}';
}

/// Auger duty from live on/off seconds. Null when the grill sent neither.
int? haTabletAugerPercent(Map<String, dynamic>? live, {required bool augerOn}) {
  if (live != null) {
    final on = _num(live['auger_on_s']) ?? _num(live['pid_auger_on_s']);
    final off = _num(live['auger_off_s']) ?? _num(live['pid_auger_off_s']);
    if (on != null && off != null && (on + off) > 0) {
      return ((on / (on + off)) * 100).round().clamp(0, 100);
    }
    if (on != null && on > 0 && (off == null || off == 0)) return 100;
  }
  return augerOn ? 100 : 0;
}

String haTabletFirepotStatus({
  required bool go,
  required double? firepotF,
  required bool hotrodOn,
  required bool firepotSensorError,
  Map<String, dynamic>? live,
}) {
  if (firepotSensorError) return 'ERR';
  final lighting = live?['lighting'] == true || live?['relighting'] == true;
  if (lighting) return 'LIT';
  if (go && firepotF != null && firepotF >= 150) return 'LIT';
  if (hotrodOn) return 'HEAT';
  if (firepotF != null && firepotF >= 120) return 'WARM';
  return go ? 'WAIT' : 'OFF';
}

bool haTabletConnected(DeviceState s, {required bool demo}) {
  if (demo) return true;
  return s.connected || s.grillDataLive;
}

String haTabletRecipeModeLine(DeviceState s, {bool demo = false}) {
  if (demo) {
    return 'Recipe Mode • FINISH ${s.setpointF.round()}°F';
  }
  final status = s.recipeStatus.trim().toLowerCase();
  if (status == 'running') {
    final name = s.recipeWaitingName.trim();
    final set = s.setpointF.round();
    if (name.isNotEmpty) return 'Recipe Mode • $name  $set°F';
    return 'Recipe Mode • FINISH $set°F';
  }
  if (s.recipeWaiting || status == 'waiting') {
    final name = s.recipeWaitingName.trim();
    return name.isEmpty ? 'Recipe waiting' : 'Recipe waiting • $name';
  }
  if (!s.go) return 'Cook Mode • OFF';
  final mode = s.cookMode.trim().isEmpty ? 'Heat' : s.cookMode.trim();
  return 'Cook Mode • $mode ${s.setpointF.round()}°F';
}

HaTabletRecipeView haTabletRecipeView({
  required DeviceState state,
  required bool demo,
  PortalRecipe? recipe,
}) {
  if (demo &&
      state.recipeStatus.trim().toLowerCase() != 'running' &&
      !state.recipeWaiting) {
    return _demoBrisketView(state);
  }

  final status = state.recipeStatus.trim().toLowerCase();
  final running = status == 'running';
  final waiting = state.recipeWaiting || status == 'waiting';
  if (!running && !waiting) {
    return const HaTabletRecipeView(
      title: 'RECIPE STEPS',
      subtitle: 'No recipe running',
      steps: [],
      idle: true,
    );
  }

  final name = (recipe?.name.trim().isNotEmpty == true)
      ? recipe!.name.trim()
      : (state.recipeWaitingName.trim().isNotEmpty
          ? state.recipeWaitingName.trim()
          : 'Recipe');
  final lines = recipe?.lines ?? const <String>[];
  final count = lines.isNotEmpty
      ? lines.length
      : (state.recipeStepCount > 0 ? state.recipeStepCount : 0);
  final active = state.recipeStep.clamp(0, count == 0 ? 0 : count - 1);
  final steps = <HaTabletRecipeStep>[
    for (var i = 0; i < count; i++)
      HaTabletRecipeStep(
        index: i + 1,
        title: lines.isNotEmpty ? _stepTitle(lines[i]) : 'Step ${i + 1}',
        detail: lines.isNotEmpty ? _stepDetail(lines[i]) : '',
        status: waiting
            ? 'pending'
            : (i < active
                ? 'done'
                : (i == active ? 'active' : 'pending')),
      ),
  ];
  return HaTabletRecipeView(
    title: 'RECIPE STEPS',
    subtitle: waiting ? '$name  •  waiting to start' : name,
    steps: steps,
    idle: false,
  );
}

HaTabletRecipeView _demoBrisketView(DeviceState state) {
  const titles = [
    ('Ignite & Smoke 2 hrs', 'Lvl 3 (170-190°F)'),
    ('Step Up to Cook', '225°F'),
    ('Climb to Stall', 'RFX 165°F'),
    ('Wrap & Bump', '275°F'),
    ('Finish @ 203°F', 'Hold 150°F'),
  ];
  final hours = state.cookRunS / 3600.0;
  final active = hours < 2
      ? 0
      : hours < 6
          ? 1
          : hours < 12
              ? 2
              : hours < 16
                  ? 3
                  : 4;
  return HaTabletRecipeView(
    title: 'RECIPE STEPS',
    subtitle: '18-hr Full Packer Brisket',
    idle: false,
    steps: [
      for (var i = 0; i < titles.length; i++)
        HaTabletRecipeStep(
          index: i + 1,
          title: titles[i].$1,
          detail: titles[i].$2,
          status: i < active
              ? 'done'
              : (i == active ? 'active' : 'pending'),
        ),
    ],
  );
}

String _stepTitle(String line) {
  final t = line.trim();
  if (t.length <= 28) return t;
  return '${t.substring(0, 27)}…';
}

String _stepDetail(String line) {
  final t = line.trim();
  if (t.length <= 28) return '';
  return t;
}

double? _num(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

Duration? haTabletRecipeTarget(DeviceState state, {required bool demo}) {
  if (demo) return const Duration(hours: 18);
  return null;
}
