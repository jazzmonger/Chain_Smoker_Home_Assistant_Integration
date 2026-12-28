import 'package:flutter/material.dart';

import '../models/device_state.dart';
import '../portal_api.dart';
import '../recipe_form.dart';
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
    this.remainingS = -1,
    this.pendingSkip = false,
    this.probeText = '',
  });

  final int index;
  final String title;
  final String detail;

  /// `done`, `active`, or `pending`.
  final String status;

  /// Seconds left on a timed active step. Negative when there is no countdown.
  final int remainingS;

  /// A later step marked to be skipped when the cook reaches it.
  final bool pendingSkip;

  /// Live probe reading for the upper-right of this step. Empty when none.
  final String probeText;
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

/// Active-step countdown. Hours stay unpadded; minutes and seconds do not.
String haTabletStepCountdown(int seconds) {
  var s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$sec';
  return '$m:$sec';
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

/// Concise row summary from the stored step fields. Empty when nothing useful is present.
String haTabletStepSummary(
  Map<String, dynamic> stored, {
  String? timelineLine,
}) {
  final parts = <String>[];
  final custom = _customStepTitle(stored);
  if (custom != null) parts.add(custom);

  final draft = RecipeStepDraft.fromStored(stored);
  final action = draft.action;
  if (action == 'off') {
    parts.add('Turn off');
  } else if (action == 'wait_time') {
    final duration = _durationLabel(draft);
    if (duration != null) parts.add('Wait $duration');
  } else if (action == 'wait_temp') {
    final probe = _probeLabel(draft.probeIndex);
    final temp = _tempLabel(draft.probeTempF);
    if (probe != null && temp != null) {
      parts.add('Wait until $probe reaches $temp');
    } else if (temp != null) {
      parts.add('Wait until probe reaches $temp');
    }
  } else if (action == 'notify') {
    final msg = draft.message.trim();
    parts.add(msg.isEmpty ? 'Notify' : 'Notify: $msg');
  } else if (action == 'heat' || action == 'smoke') {
    if (action == 'heat') {
      final temp = _tempLabel(draft.setpointF);
      parts.add(temp == null ? 'Heat' : 'Heat $temp');
    } else {
      final level = draft.smokeLevel.trim();
      final temp = stored.containsKey('setpoint_f')
          ? _tempLabel(draft.setpointF)
          : null;
      if (level.isNotEmpty && temp != null) {
        parts.add('Smoke level $level · $temp');
      } else if (level.isNotEmpty) {
        parts.add('Smoke level $level');
      } else if (temp != null) {
        parts.add('Smoke $temp');
      } else {
        parts.add('Smoke');
      }
    }
    final until = _untilLabel(draft);
    if (until != null) parts.add(until);
    if (draft.waitTarget) parts.add('Waits until chamber is within 5°F');
  }

  if (draft.waitUser) parts.add('Waits for you to continue');

  final note = _stepNote(stored);
  if (note != null && !parts.any((part) => part.contains(note))) {
    parts.add(note);
  }

  if (parts.isEmpty) {
    final line = timelineLine?.trim() ?? '';
    if (line.isNotEmpty && !_isGenericStepTitle(line)) return line;
    return '';
  }
  return parts.join(' · ');
}

HaTabletRecipeView haTabletRecipeView({
  required DeviceState state,
  required bool demo,
  PortalRecipe? recipe,
  int remainingS = -1,
  int skipMask = 0,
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
  final stored = recipe == null
      ? const <Map<String, dynamic>>[]
      : recipeActiveSteps(recipe.steps);
  final lines = recipe?.lines ?? const <String>[];
  final count = stored.isNotEmpty
      ? stored.length
      : (lines.isNotEmpty
          ? lines.length
          : (state.recipeStepCount > 0 ? state.recipeStepCount : 0));
  final active = state.recipeStep.clamp(0, count == 0 ? 0 : count - 1);
  final showCountdown = running && remainingS >= 0 && !state.recipeWaitTemp;
  final steps = <HaTabletRecipeStep>[
    for (var i = 0; i < count; i++)
      HaTabletRecipeStep(
        index: i + 1,
        title: 'Step ${i + 1}',
        detail: _detailFor(
          index: i,
          stored: stored,
          lines: lines,
        ),
        status: waiting
            ? 'pending'
            : (i < active
                ? 'done'
                : (i == active ? 'active' : 'pending')),
        remainingS: showCountdown && i == active ? remainingS : -1,
        pendingSkip: running &&
            i > active &&
            i < 48 &&
            (skipMask & (1 << i)) != 0,
        probeText: _probeTextFor(
          state: state,
          index: i,
          stored: stored,
          lines: lines,
        ),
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
          remainingS: i == active && state.recipeRemainingS >= 0
              ? state.recipeRemainingS
              : -1,
        ),
    ],
  );
}

String _probeTextFor({
  required DeviceState state,
  required int index,
  required List<Map<String, dynamic>> stored,
  required List<String> lines,
}) {
  int? jack;
  if (index < stored.length) {
    jack = recipeStepProbeIndex(stored[index]);
  } else if (index < lines.length) {
    jack = recipeTimelineProbeIndex(lines[index]);
  }
  if (jack == null) return '';
  double? tempF;
  for (final probe in state.probesLocal.probes) {
    if (probe.id != 'meat$jack') continue;
    tempF = probe.tempF;
    break;
  }
  final value = tempF == null || !tempF.isFinite ? '--' : '${tempF.round()}°';
  return 'P$jack $value';
}

String _detailFor({
  required int index,
  required List<Map<String, dynamic>> stored,
  required List<String> lines,
}) {
  final line = index < lines.length ? lines[index] : null;
  if (index < stored.length) {
    return haTabletStepSummary(stored[index], timelineLine: line);
  }
  final text = line?.trim() ?? '';
  if (text.isEmpty || _isGenericStepTitle(text)) return '';
  return text;
}

String? _customStepTitle(Map<String, dynamic> stored) {
  for (final key in ['title', 'name', 'label']) {
    final raw = stored[key]?.toString().trim() ?? '';
    if (raw.isEmpty || _isGenericStepTitle(raw)) continue;
    return raw;
  }
  return null;
}

String? _stepNote(Map<String, dynamic> stored) {
  for (final key in ['notes', 'note', 'description']) {
    final raw = stored[key]?.toString().trim() ?? '';
    if (raw.isEmpty || _isGenericStepTitle(raw)) continue;
    return raw;
  }
  return null;
}

bool _isGenericStepTitle(String text) {
  return RegExp(r'^step\s*\d+$', caseSensitive: false).hasMatch(text.trim());
}

String? _untilLabel(RecipeStepDraft draft) {
  if (draft.untilKind == 'duration_min') {
    final duration = _durationLabel(draft);
    return duration == null ? null : 'for $duration';
  }
  if (draft.untilKind == 'chamber_temp_f') {
    final temp = _tempLabel(draft.chamberTempF);
    return temp == null ? null : 'until chamber reaches $temp';
  }
  if (draft.untilKind == 'probe') {
    final probe = _probeLabel(draft.probeIndex);
    final temp = _tempLabel(draft.probeTempF);
    if (probe != null && temp != null) {
      return 'until $probe reaches $temp';
    }
    if (temp != null) return 'until probe reaches $temp';
  }
  return null;
}

String? _durationLabel(RecipeStepDraft draft) {
  final h = int.tryParse(draft.durH.trim()) ?? 0;
  final m = int.tryParse(draft.durM.trim()) ?? 0;
  final s = int.tryParse(draft.durS.trim()) ?? 0;
  if (h <= 0 && m <= 0 && s <= 0) return null;
  final parts = <String>[];
  if (h > 0) parts.add(h == 1 ? '1 hr' : '$h hr');
  if (m > 0) parts.add('$m min');
  if (s > 0) parts.add('$s s');
  return parts.join(' ');
}

String? _tempLabel(String raw) {
  final n = double.tryParse(raw.trim());
  if (n == null || !n.isFinite) return null;
  return '${n.round()}°F';
}

String? _probeLabel(String raw) {
  final n = int.tryParse(raw.trim());
  if (n == null || n < 1 || n > 4) return null;
  return 'probe $n';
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
