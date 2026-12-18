/// Recipe editor form shared with the portal.
///
/// The save body and the timeline sentences are specified in
/// docs/COOK_RECIPE_ENGINE.md. Create and modify both post this form.
library;

import 'all_temps_palette.dart';

class RecipeFormProblem {
  const RecipeFormProblem({required this.message, this.step, this.field});

  final String message;

  /// 1-based step, when the problem is on a step.
  final int? step;

  /// Form field name (`name`, `dur_s`, `setpoint_f`, ...).
  final String? field;
}

final startupNotifyPattern = RegExp(r'^Recipe .+ on \{smokername\} is starting up\.$');

/// Step 1. `{smokername}` is the controller name when the alert is sent.
String startupNotifyMessage(String name) {
  const prefix = 'Recipe ';
  const suffix = ' on {smokername} is starting up.';
  var title = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (title.isEmpty) title = 'Untitled';
  final room = 96 - prefix.length - suffix.length;
  if (title.length > room) title = title.substring(0, room).trimRight();
  return '$prefix$title$suffix';
}

bool isStartupNotifyMessage(String message) => startupNotifyPattern.hasMatch(message.trim());

/// Menu row for jack 1..4. A renamed probe is `P2: Flat`. The default is `P2`.
String recipeProbeChoiceLabel(int jack, List<String> names) {
  final tag = 'P$jack';
  if (jack < 1 || jack > 4 || names.length < jack) return tag;
  final clean = sanitizeControllerProbeName(names[jack - 1]);
  if (clean == null || clean.toUpperCase() == tag) return tag;
  return '$tag: $clean';
}

/// One step in the phone editor. Values match the portal form fields.
class RecipeStepDraft {
  RecipeStepDraft()
      : action = 'smoke',
        enabled = true,
        setpointF = '225',
        smokeLevel = '3',
        untilKind = 'duration_min',
        durH = '0',
        durM = '0',
        durS = '0',
        chamberTempF = '203',
        probeIndex = '1',
        probeTempF = '203',
        waitTarget = false,
        message = '',
        notifyApp = true,
        notifyStart = false,
        notifyDone = false,
        waitUser = false;

  String action;
  bool enabled;
  String setpointF;
  String smokeLevel;
  String untilKind;
  String durH;
  String durM;
  String durS;
  String chamberTempF;
  String probeIndex;
  String probeTempF;
  bool waitTarget;
  String message;
  bool notifyApp;
  bool notifyStart;
  bool notifyDone;
  bool waitUser;

  void _stampNotifies(Map<String, dynamic> step) {
    if (action == 'notify') return;
    if (notifyStart) step['notify_start'] = true;
    if (notifyDone) step['notify_done'] = true;
  }

  factory RecipeStepDraft.startup(String name) {
    final draft = RecipeStepDraft();
    draft.action = 'notify';
    draft.message = startupNotifyMessage(name);
    draft.notifyApp = true;
    return draft;
  }

  factory RecipeStepDraft.fromStored(Map<String, dynamic> raw) {
    final draft = RecipeStepDraft();
    draft.action = raw['action']?.toString() ?? 'smoke';
    draft.enabled = raw['enabled'] != false;
    draft.setpointF = _numText(raw['setpoint_f'], '225');
    final level = raw['smoke_level']?.toString();
    if (level != null && level.isNotEmpty) {
      draft.smokeLevel = level;
    } else {
      final p = _asInt(raw['p_index']);
      if (p == 5) {
        draft.smokeLevel = 'Adaptive';
      } else if (p != null) {
        draft.smokeLevel = '${p + 1}';
      }
    }
    final until = raw['until'];
    if (until is Map) {
      final u = Map<String, dynamic>.from(until);
      final kind = u['kind']?.toString();
      final total = _storedDurationSeconds(u);
      if (kind == 'duration_min' || (total != null && kind != 'chamber_temp_f' && kind != 'probe')) {
        draft.untilKind = 'duration_min';
        if (total != null) _applyDuration(draft, total);
      } else if (kind == 'chamber_temp_f' || u.containsKey('chamber_temp_f')) {
        draft.untilKind = 'chamber_temp_f';
        draft.chamberTempF = _numText(u['chamber_temp_f'], '203');
      } else if (kind == 'probe' || u['probe'] is Map) {
        draft.untilKind = 'probe';
        final probe = u['probe'] is Map ? Map<String, dynamic>.from(u['probe'] as Map) : u;
        draft.probeIndex = _asInt(probe['index'])?.toString() ?? '1';
        draft.probeTempF = _numText(probe['temp_f'], '203');
      }
    }
    if (draft.action == 'notify') {
      draft.message = raw['message']?.toString() ?? '';
      draft.notifyApp = raw['notify_app'] == true || raw['notify_sms'] == true;
    }
    draft.waitTarget = raw['wait_target'] == true;
    draft.notifyStart = raw['notify_start'] == true;
    draft.notifyDone = raw['notify_done'] == true;
    draft.waitUser = raw['wait_user'] == true;
    return draft;
  }

  /// Body item for POST and PATCH. Same shape as the portal `collectStep`.
  Map<String, dynamic> toFormMap() {
    if (action == 'off') {
      final off = <String, dynamic>{'action': action, 'until_kind': 'immediate'};
      if (!enabled) off['enabled'] = false;
      _stampNotifies(off);
      return off;
    }
    if (action == 'wait_time') {
      final step = <String, dynamic>{
        'action': action,
        'duration_h': _parseInt(durH),
        'duration_m': _parseInt(durM),
        'duration_s': _parseInt(durS),
      };
      if (!enabled) step['enabled'] = false;
      _stampNotifies(step);
      return step;
    }
    if (action == 'wait_temp') {
      final temp = double.tryParse(probeTempF.trim());
      final step = <String, dynamic>{
        'action': action,
        'probe_index': _indexOr(probeIndex),
        'probe_temp_f': (temp != null && temp.isFinite) ? temp : 0,
      };
      if (!enabled) step['enabled'] = false;
      if (waitUser) step['wait_user'] = true;
      _stampNotifies(step);
      return step;
    }
    if (action == 'notify') {
      final step = <String, dynamic>{
        'action': action,
        'message': message.trim(),
        'notify_app': true,
      };
      if (!enabled) step['enabled'] = false;
      if (waitUser) step['wait_user'] = true;
      return step;
    }
    final step = <String, dynamic>{
      'action': action,
      'until_kind': untilKind,
      'duration_h': _parseInt(durH),
      'duration_m': _parseInt(durM),
      'duration_s': _parseInt(durS),
      'chamber_temp_f': _numOr(chamberTempF, 200),
      'probe_index': _indexOr(probeIndex),
      'probe_temp_f': _numOr(probeTempF, 165),
    };
    if (action == 'heat') {
      step['setpoint_f'] = _numOr(setpointF, 225);
      if (waitTarget) step['wait_target'] = true;
    } else {
      step['smoke_level'] = smokeLevel;
    }
    if (!enabled) step['enabled'] = false;
    _stampNotifies(step);
    return step;
  }
}

/// Local checks. Same cases and sentences as `stepProblem` in portal-recipes.js.
RecipeFormProblem? validateRecipeForm(String name, List<RecipeStepDraft> steps) {
  if (name.trim().isEmpty) {
    return const RecipeFormProblem(message: 'Enter a recipe name.', field: 'name');
  }
  if (steps.isEmpty || steps.length > 48) {
    return const RecipeFormProblem(message: 'steps must be a list of 1..48 items');
  }
  const maxSeconds = 14 * 24 * 3600;
  for (var i = 0; i < steps.length; i++) {
    final s = steps[i].toFormMap();
    final n = i + 1;
    final total = (s['duration_h'] as int? ?? 0) * 3600 +
        (s['duration_m'] as int? ?? 0) * 60 +
        (s['duration_s'] as int? ?? 0);
    final action = s['action'];
    final timed = action == 'wait_time' ||
        ((action == 'heat' || action == 'smoke') && s['until_kind'] == 'duration_min');
    if (timed && total <= 0) {
      return RecipeFormProblem(
        step: n,
        field: 'dur_s',
        message: 'Step $n: enter a duration of at least 1 second',
      );
    }
    if (timed && total > maxSeconds) {
      return RecipeFormProblem(
        step: n,
        field: 'dur_h',
        message: 'Step $n: duration must be 14 days or less',
      );
    }
    final setpoint = s['setpoint_f'];
    if (action == 'heat' && (setpoint is! num || setpoint < 140 || setpoint > 450)) {
      return RecipeFormProblem(
        step: n,
        field: 'setpoint_f',
        message: 'Step $n: setpoint must be 140 to 450 F',
      );
    }
    final chamber = s['chamber_temp_f'];
    if ((action == 'heat' || action == 'smoke') &&
        s['until_kind'] == 'chamber_temp_f' &&
        (chamber is! num || chamber < 100 || chamber > 500)) {
      return RecipeFormProblem(
        step: n,
        field: 'chamber_temp_f',
        message: 'Step $n: chamber temperature must be 100 to 500 F',
      );
    }
    final probe = action == 'wait_temp' ||
        ((action == 'heat' || action == 'smoke') && s['until_kind'] == 'probe');
    final probeTemp = s['probe_temp_f'];
    if (probe && (probeTemp is! num || probeTemp < 32 || probeTemp > 300)) {
      return RecipeFormProblem(
        step: n,
        field: 'probe_temp_f',
        message: 'Step $n: probe temperature must be 32 to 300 F',
      );
    }
    if (action == 'notify') {
      final message = (s['message'] as String? ?? '');
      if (message.isEmpty) {
        return RecipeFormProblem(
          step: n,
          field: 'notify_message',
          message: 'Step $n: enter a notification message',
        );
      }
      if (message.length > 160) {
        return RecipeFormProblem(
          step: n,
          field: 'notify_message',
          message: 'Step $n: notification message must be 160 characters or less',
        );
      }
    }
  }
  return null;
}

/// Preview lines. Disabled steps are hidden. Off is appended when missing.
List<String> recipeTimeline(List<RecipeStepDraft> steps) {
  final active = <Map<String, dynamic>>[
    for (final step in steps)
      if (step.enabled) step.toFormMap(),
  ];
  if (active.isEmpty || active.last['action'] != 'off') {
    active.add({'action': 'off', 'until_kind': 'immediate'});
  }
  return [for (final step in active) plainStepLine(step)];
}

/// Same words as `step_plain_summary` in recipe_schema.py.
String plainStepLine(Map<String, dynamic> step) {
  final action = step['action'];
  if (action == 'off') return 'Turn off Smoker';
  if (action == 'wait_time') return 'Wait for ${_durationParts(step)}';
  if (action == 'wait_temp') {
    var line =
        'Wait until probe ${step['probe_index']} reaches ${_tempText(step['probe_temp_f'])} F';
    if (step['wait_user'] == true) line += '. Waits for you to continue';
    return line;
  }
  if (action == 'notify') {
    final msg = (step['message'] as String? ?? '').trim();
    var line = msg.isEmpty ? 'Notify by app notification' : 'Notify by app notification: $msg';
    if (step['wait_user'] == true) line += '. Waits for you to continue';
    return line;
  }
  final mode = action == 'heat'
      ? 'Heat at ${_tempText(step['setpoint_f'] ?? 225)} F'
      : (step['smoke_level'] == 'Adaptive'
          ? 'Smoking at Adaptive'
          : 'Smoking at level ${step['smoke_level'] ?? '3'}');
  final until = step['until_kind'];
  var line = mode;
  if (until == 'duration_min') {
    line = '$mode for ${_durationParts(step)}';
  } else if (until == 'chamber_temp_f') {
    line = '$mode until chamber reaches ${_tempText(step['chamber_temp_f'])} F';
  } else if (until == 'probe') {
    line = '$mode until probe ${step['probe_index']} reaches ${_tempText(step['probe_temp_f'])} F';
  }
  if (step['wait_target'] == true) {
    line += '. Waits until chamber is within 5 F';
  }
  return line;
}

String previousStepSummary(RecipeStepDraft draft) => plainStepLine(draft.toFormMap());

int? _storedDurationSeconds(Map<String, dynamic> until) {
  if (until.containsKey('duration_s') &&
      !until.containsKey('hours') &&
      !until.containsKey('minutes') &&
      !until.containsKey('seconds')) {
    return _asInt(until['duration_s']);
  }
  if (until.containsKey('hours') || until.containsKey('minutes') || until.containsKey('seconds')) {
    return (_asInt(until['hours']) ?? 0) * 3600 +
        (_asInt(until['minutes']) ?? 0) * 60 +
        (_asInt(until['seconds']) ?? _asInt(until['duration_s']) ?? 0);
  }
  if (until.containsKey('duration_min')) {
    final minutes = until['duration_min'];
    final n = minutes is num ? minutes.toDouble() : double.tryParse('$minutes');
    if (n == null) return null;
    return (n * 60).round();
  }
  return null;
}

void _applyDuration(RecipeStepDraft draft, int total) {
  if (total < 0) total = 0;
  draft.durH = '${total ~/ 3600}';
  draft.durM = '${(total % 3600) ~/ 60}';
  draft.durS = '${total % 60}';
}

String _durationParts(Map<String, dynamic> step) {
  final h = step['duration_h'] as int? ?? 0;
  final m = step['duration_m'] as int? ?? 0;
  final s = step['duration_s'] as int? ?? 0;
  final parts = <String>[];
  if (h != 0) parts.add('$h h');
  if (m != 0) parts.add('$m m');
  if (s != 0 || parts.isEmpty) parts.add('$s s');
  return parts.join(' ');
}

String _tempText(Object? value) {
  final n = value is num ? value.toDouble() : double.tryParse('$value');
  if (n == null) return '$value';
  return n.round().toString();
}

String _numText(Object? value, String fallback) {
  if (value == null) return fallback;
  final n = value is num ? value.toDouble() : double.tryParse('$value');
  if (n == null) return fallback;
  if (n == n.roundToDouble()) return n.round().toString();
  return n.toString();
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value?.toString() ?? '');
}

int _parseInt(String raw) => int.tryParse(raw.trim()) ?? 0;

int _indexOr(String raw) {
  final n = _parseInt(raw);
  return n == 0 ? 1 : n;
}

/// Portal `parseFloat(value) || fallback` (0 counts as empty).
double _numOr(String raw, double fallback) {
  final n = double.tryParse(raw.trim());
  if (n == null || n == 0) return fallback;
  return n;
}

/// Controller jack 1..4 when this step ends on a probe temperature.
/// Stored steps use `until.kind` / `until.index`. The editor form uses
/// `until_kind` / `probe_index`. A notify that mentions a probe is not one.
int? recipeStepProbeIndex(Map<String, dynamic> step) {
  final action = step['action']?.toString();
  if (action == 'wait_temp') {
    return _probeJack(step['probe_index'] ?? _storedProbe(step)?['index']);
  }
  final until = step['until'];
  if (until is Map) {
    final stored = _storedProbe(step);
    if (stored == null && until['kind']?.toString() != 'probe') return null;
    return _probeJack(stored?['index'] ?? until['index']);
  }
  if ((action == 'heat' || action == 'smoke') && step['until_kind'] == 'probe') {
    return _probeJack(step['probe_index']);
  }
  return null;
}

/// Enabled steps, in timeline order. Off is appended when it is missing.
List<Map<String, dynamic>> recipeActiveSteps(List<Map<String, dynamic>> steps) {
  final kept = <Map<String, dynamic>>[
    for (final step in steps)
      if (step['enabled'] != false) Map<String, dynamic>.from(step),
  ];
  if (kept.isEmpty || kept.last['action'] != 'off') {
    kept.add({
      'action': 'off',
      'until': {'kind': 'immediate'},
    });
  }
  return kept;
}

/// Timeline sentence from the portal, when the stored steps are not beside it.
int? recipeTimelineProbeIndex(String line) {
  final match = RegExp(
    r'(?:^Wait until probe | until probe )(\d+) reaches',
  ).firstMatch(line);
  if (match == null) return null;
  return _probeJack(match.group(1));
}

Map<String, dynamic>? _storedProbe(Map<String, dynamic> step) {
  final until = step['until'];
  if (until is! Map) return null;
  if (until['probe'] is Map) return Map<String, dynamic>.from(until['probe'] as Map);
  if (until['kind']?.toString() == 'probe') return Map<String, dynamic>.from(until);
  return null;
}

int? _probeJack(Object? raw) {
  final n = _asInt(raw);
  if (n == null || n < 1 || n > 4) return null;
  return n;
}
