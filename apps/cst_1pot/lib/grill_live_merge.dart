import 'models/device_state.dart';
import 'models/live_probes.dart';
import 'pellet_level_hw.dart';

bool _boolish(Object? raw) {
  if (raw is bool) return raw;
  if (raw == 1 || raw == '1' || raw == 'true') return true;
  if (raw == 0 || raw == '0' || raw == 'false') return false;
  return false;
}

DeviceState applyWifiFromLive(DeviceState cur, Map<String, dynamic> j) {
  if (j['wifi_sta_up'] is! bool) return cur;
  final staUp = j['wifi_sta_up'] as bool;
  if (!staUp) {
    return cur.copyWith(grillWifiStaUp: false, wifiSsid: '', wifiIp: '');
  }
  final ssid = j['wifi_ssid'] is String ? (j['wifi_ssid'] as String).trim() : '';
  final ip = j['wifi_ip'] is String ? (j['wifi_ip'] as String).trim() : '';
  return cur.copyWith(
    grillWifiStaUp: true,
    wifiSsid: ssid.isNotEmpty ? ssid : cur.wifiSsid,
    wifiIp: ip.isNotEmpty ? ip : cur.wifiIp,
  );
}

/// `recipe` block on cst/live: waiting = loaded, not running until Start.
bool? recipeWaitingFromLive(Map<String, dynamic> j) {
  final r = j['recipe'];
  if (r is Map) return r['status']?.toString() == 'waiting';
  if (j.containsKey('meat_probe_en') && j.containsKey('resume_max_s')) {
    return false;
  }
  return null;
}

String? recipeNameFromLive(Map<String, dynamic> j) {
  final r = j['recipe'];
  if (r is! Map) return null;
  final name = r['name']?.toString().trim() ?? '';
  return name.isNotEmpty ? name : (r['id']?.toString() ?? '');
}

/// Null when this frame says nothing about recipes. Empty when it says none loaded.
String? recipeStrFromLive(Map<String, dynamic> j, String key) {
  final r = j['recipe'];
  if (r is Map) {
    final raw = r[key]?.toString() ?? '';
    if (key == 'status' && raw == 'completed') return 'done';
    return raw;
  }
  if (j.containsKey('meat_probe_en') && j.containsKey('resume_max_s')) {
    return '';
  }
  return null;
}

bool? recipeBoolFromLive(Map<String, dynamic> j, String key) {
  final r = j['recipe'];
  if (r is! Map || !r.containsKey(key)) return null;
  return r[key] == true;
}

int? recipeIntFromLive(Map<String, dynamic> j, String key) {
  final r = j['recipe'];
  if (r is! Map) return null;
  final v = r[key];
  return v is num ? v.round() : null;
}

DeviceState applyRecipeFromLive(DeviceState cur, Map<String, dynamic> j) {
  return cur.copyWith(
    recipeWaiting: recipeWaitingFromLive(j) ?? cur.recipeWaiting,
    recipeWaitingName: recipeNameFromLive(j) ?? cur.recipeWaitingName,
    recipeId: recipeStrFromLive(j, 'id') ?? cur.recipeId,
    recipeLoadErr: j['recipe_load_err'] is String
        ? j['recipe_load_err'] as String
        : cur.recipeLoadErr,
    recipeLoadErrId: j['recipe_load_err_id'] is String
        ? j['recipe_load_err_id'] as String
        : cur.recipeLoadErrId,
    recipeStatus: recipeStrFromLive(j, 'status') ?? cur.recipeStatus,
    recipeStep: recipeIntFromLive(j, 'step_index') ?? cur.recipeStep,
    recipeStepCount: recipeIntFromLive(j, 'step_count') ?? cur.recipeStepCount,
    recipeRunId: recipeIntFromLive(j, 'run_id') ?? cur.recipeRunId,
    recipeRemainingS: recipeIntFromLive(j, 'remaining_s') ?? cur.recipeRemainingS,
    recipeWaitTemp: recipeBoolFromLive(j, 'wait_temp') ?? cur.recipeWaitTemp,
    recipeSuspended: recipeBoolFromLive(j, 'suspended') ??
        (recipeStrFromLive(j, 'status') == null ? cur.recipeSuspended : false),
    recipeAwaitUser: recipeBoolFromLive(j, 'await_user') ??
        (recipeStrFromLive(j, 'status') == null ? cur.recipeAwaitUser : false),
    recipeChoice: recipeStrFromLive(j, 'choice') ?? cur.recipeChoice,
    recipeChoiceN: recipeIntFromLive(j, 'choice_n') ?? cur.recipeChoiceN,
    recipeSkipMask: recipeIntFromLive(j, 'skip_mask') ?? cur.recipeSkipMask,
  );
}

/// Installed core image. The grill publishes `core_fw` / `fw`; older
/// payloads used `firmware_version` or `fw_s3`.
String? coreFirmwareFromLive(Map<String, dynamic> j) {
  for (final key in const ['core_fw', 'fw', 'firmware_version', 'fw_s3']) {
    final v = j[key];
    if (v is! String) continue;
    final t = v.trim();
    if (t.isEmpty || t == 'unknown') continue;
    return t;
  }
  return null;
}

String? commsFirmwareFromLive(Map<String, dynamic> j) {
  final v = j['comms_fw'];
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

String? hwRevisionFromLive(Map<String, dynamic> j) {
  final v = j['hw_revision'];
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

DeviceState applyFirmwareFromLive(DeviceState cur, Map<String, dynamic> j) {
  final core = coreFirmwareFromLive(j);
  final comms = commsFirmwareFromLive(j);
  final hw = hwRevisionFromLive(j);
  var progress = cur.fwProgress;
  if (j['fw_progress'] is num) {
    progress = (j['fw_progress'] as num).round();
  }
  final note = j['fw_update_note'] is String
      ? (j['fw_update_note'] as String).trim()
      : cur.fwUpdateNote;
  return cur.copyWith(
    firmwareVersion: (core != null && core.isNotEmpty) ? core : cur.firmwareVersion,
    commsFw: (comms != null && comms.isNotEmpty) ? comms : cur.commsFw,
    hwRevision: (hw != null && hw.isNotEmpty) ? hw : cur.hwRevision,
    fwTarget: j['fw_target'] is String ? (j['fw_target'] as String).trim() : cur.fwTarget,
    fwProgress: progress,
    fwUpdateNote: note,
    fwInstallComms: j['fw_install_comms'] is String
        ? (j['fw_install_comms'] as String).trim()
        : cur.fwInstallComms,
    fwInstallCore: j['fw_install_core'] is String
        ? (j['fw_install_core'] as String).trim()
        : cur.fwInstallCore,
    fwCatComms: j['fw_cat_comms'] is String
        ? (j['fw_cat_comms'] as String).trim()
        : cur.fwCatComms,
    fwCatCore: j['fw_cat_core'] is String
        ? (j['fw_cat_core'] as String).trim()
        : cur.fwCatCore,
    fwCatChannel: j['fw_cat_channel'] is String
        ? (j['fw_cat_channel'] as String).trim()
        : cur.fwCatChannel,
    fwCatOk: j.containsKey('fw_cat_ok') ? _boolish(j['fw_cat_ok']) : cur.fwCatOk,
    fwCatSeq: j['fw_cat_seq'] is num ? (j['fw_cat_seq'] as num).round() : cur.fwCatSeq,
  );
}

const meatProbeBuiltinNames = <String>[
  'Generic Curved Probe',
  'ET-73 HM',
  'ET-73 SP',
  'ThermoWorks',
  'iGrill',
];

String meatProbeProfileLabel(DeviceState s, int index) {
  if (index < 0 || index >= s.meatProbeProfile.length) {
    return meatProbeBuiltinNames.first;
  }
  final id = s.meatProbeProfile[index];
  if (id >= 0 && id < meatProbeBuiltinNames.length) {
    return meatProbeBuiltinNames[id];
  }
  if (id == 5 || id == 6) {
    final slot = id - 5;
    if (slot < s.meatCalNames.length && s.meatCalNames[slot].isNotEmpty) {
      return s.meatCalNames[slot];
    }
    return id == 5 ? 'Custom 1' : 'Custom 2';
  }
  final slot = id - meatProbeBuiltinNames.length - 2;
  if (slot >= 0 && slot < s.meatProbeCurves.length && s.meatProbeCurves[slot].used) {
    return s.meatProbeCurves[slot].name;
  }
  return meatProbeBuiltinNames.first;
}

List<int>? meatProbeProfileFromLive(Map<String, dynamic> j) {
  final raw = j['meat_probe_profile'];
  if (raw is! List || raw.length < 4) return null;
  return [
    for (var i = 0; i < 4; i++) raw[i] is num ? (raw[i] as num).round() : 0,
  ];
}

MeatProbeCurve _curveFromLive(Object? raw) {
  if (raw is! Map) return const MeatProbeCurve();
  double numOf(String key) {
    final v = raw[key];
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? 0;
  }

  final name = raw['n']?.toString() ?? '';
  return MeatProbeCurve(name: name, a: numOf('a'), b: numOf('b'), c: numOf('c'));
}

List<MeatProbeCurve>? meatProbeCurvesFromLive(Map<String, dynamic> j) {
  final raw = j['meat_probe_curves'];
  if (raw is! List || raw.length < 4) return null;
  return [for (var i = 0; i < 4; i++) _curveFromLive(raw[i])];
}

bool meatProbeCurveCommandMatches(Map<String, dynamic> want, Map<String, dynamic> snap) {
  final slotRaw = want['meat_probe_curve'];
  final slot = slotRaw is num ? slotRaw.toInt() : -1;
  final curves = snap['meat_probe_curves'];
  if (curves is! List || slot < 0 || slot >= curves.length) return false;
  final obj = curves[slot];
  if (obj is! Map) return false;
  if ('${obj['n'] ?? ''}' != '${want['name'] ?? ''}') return false;
  bool close(String key) {
    final need = want[key];
    if (need is! num) return true;
    final got = obj[key];
    final g = got is num ? got.toDouble() : double.tryParse('$got');
    if (g == null) return false;
    final scale = need.abs() < 1e-12 ? 1.0 : need.abs();
    return (g - need.toDouble()).abs() / scale < 0.02;
  }

  return close('a') && close('b') && close('c');
}

bool meatCalNameCommandMatches(Map<String, dynamic> want, Map<String, dynamic> snap) {
  final slotRaw = want['slot'];
  final slot = slotRaw is num ? slotRaw.toInt() : -1;
  final raw = snap['meat_cal'];
  if (raw is! List || slot < 0 || slot >= raw.length) return false;
  final obj = raw[slot];
  if (obj is! Map) return false;
  return '${obj['n'] ?? ''}' == '${want['meat_cal_name'] ?? ''}';
}

void meatCalFromLive(
  Map<String, dynamic> j, {
  required void Function(List<String> names, List<bool> used) apply,
}) {
  final raw = j['meat_cal'];
  if (raw is! List || raw.length < 2) return;
  final names = <String>[];
  final used = <bool>[];
  for (var i = 0; i < 2; i++) {
    final obj = raw[i];
    if (obj is Map) {
      final n = obj['n']?.toString() ?? '';
      names.add(n.isEmpty ? (i == 0 ? 'Custom 1' : 'Custom 2') : n);
      used.add(obj['u'] == 1 || obj['u'] == true);
    } else {
      names.add(i == 0 ? 'Custom 1' : 'Custom 2');
      used.add(false);
    }
  }
  apply(names, used);
}

class MeatCalLive {
  const MeatCalLive(this.names, this.used);
  final List<String> names;
  final List<bool> used;
}

MeatCalLive? meatCalLiveFrom(Map<String, dynamic> j) {
  MeatCalLive? out;
  meatCalFromLive(j, apply: (names, used) {
    out = MeatCalLive(names, used);
  });
  return out;
}

/// `meat_probe_en`, `meat_probe_cal_f` and the `meat_probes` readings
/// (id, label, temp_f) on cst/live. Same mapping as the phone's LAN link.
DeviceState applyProbesFromLive(DeviceState cur, Map<String, dynamic> j) {
  var on = cur.meatProbeOn;
  final en = j['meat_probe_en'];
  if (en is List && en.length >= 4) {
    on = [for (var i = 0; i < 4; i++) en[i] == true || en[i] == 1];
  }
  var cal = cur.meatProbeCalF;
  final cf = j['meat_probe_cal_f'];
  if (cf is List && cf.length >= 4) {
    cal = [
      for (var i = 0; i < 4; i++) cf[i] is num ? (cf[i] as num).toDouble() : 0.0,
    ];
  }
  var next = cur.copyWith(
    meatProbeOn: on,
    meatProbeCalF: cal,
    meatProbeProfile: meatProbeProfileFromLive(j) ?? cur.meatProbeProfile,
    meatProbeCurves: meatProbeCurvesFromLive(j) ?? cur.meatProbeCurves,
  );
  meatCalFromLive(j, apply: (names, used) {
    next = next.copyWith(meatCalNames: names, meatCalUsed: used);
  });
  if (j['meat_probes'] is List) {
    next = next.copyWith(
      probesLocal: ProbesLocalMqtt(probes: liveMeatProbesFromLiveJson(j)),
    );
  }
  return next;
}

/// A fixed-length string list from a live array, or null when it is short or absent.
List<String>? liveStringListFromLive(
  Map<String, dynamic> j,
  String key,
  int count,
) {
  final raw = j[key];
  if (raw is! List || raw.length < count) return null;
  return [for (var i = 0; i < count; i++) raw[i]?.toString() ?? ''];
}

bool? _liveBool(Object? v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final t = v.trim().toLowerCase();
    if (t == 'true' || t == '1') return true;
    if (t == 'false' || t == '0') return false;
  }
  return null;
}

/// Controller settings the Settings screens show, read from `cst/live` or from
/// the fields of a command about to be sent. Same keys and ranges as the
/// phone's LAN link. A key that is absent leaves the current value alone.
DeviceState applySettingsFromLive(DeviceState cur, Map<String, dynamic> j) {
  double? numOf(String key) {
    final v = j[key];
    return v is num ? v.toDouble() : null;
  }

  final childIdle = j['childproof_idle_min'];
  final pelletPct = numOf('pellet_level_pct');
  final pelletMm = numOf('pellet_distance_mm');
  return cur.copyWith(
    brightnessPct: numOf('brightness_pct') ?? cur.brightnessPct,
    tzId: j['tz_id'] is String ? j['tz_id'] as String : cur.tzId,
    relightF: numOf('relight_f') ?? cur.relightF,
    chamberCalOffsetF: numOf('chamber_cal_offset_f') ?? cur.chamberCalOffsetF,
    firepotTc: _liveBool(j['firepot_tc']) ?? cur.firepotTc,
    resumePowerLoss: _liveBool(j['resume_power_loss']) ?? cur.resumePowerLoss,
    resumeMaxS: numOf('resume_max_s')?.round() ?? cur.resumeMaxS,
    cookDiag: _liveBool(j['cook_diag']) ?? cur.cookDiag,
    pelletWarnPct: numOf('pellet_warn_pct') ?? cur.pelletWarnPct,
    pelletCalEmptyMm: numOf('pellet_empty_mm') ?? cur.pelletCalEmptyMm,
    pelletCalFullMm: numOf('pellet_full_mm') ?? cur.pelletCalFullMm,
    pelletTofEnabled: _liveBool(j['pellet_tof_enabled']) ?? cur.pelletTofEnabled,
    pelletSensorInstalled: pelletSensorFlag(j) ?? cur.pelletSensorInstalled,
    applyPelletReading: j.containsKey('pellet_level_pct') ||
        j.containsKey('pellet_distance_mm'),
    pelletPct: j.containsKey('pellet_level_pct')
        ? (pelletPct != null && pelletPct >= 0 ? pelletPct : null)
        : cur.pelletPct,
    pelletDistanceMm: j.containsKey('pellet_distance_mm')
        ? (pelletMm != null && pelletMm >= 0 && pelletMm < 8190 ? pelletMm : null)
        : cur.pelletDistanceMm,
    unitsFahrenheit: _liveBool(j['units_f']) ?? cur.unitsFahrenheit,
    childproofLockEnabled:
        _liveBool(j['childproof_enabled']) ?? cur.childproofLockEnabled,
    childproofIdleMin:
        childIdle is num ? childIdle.round().clamp(1, 30) : cur.childproofIdleMin,
    doorMode: j.containsKey('door_mode') ? j['door_mode'] == true : cur.doorMode,
    doorLeftS: j['door_left_s'] is num
        ? (j['door_left_s'] as num).round()
        : cur.doorLeftS,
    cookRunS: j['cook_run_s'] is num
        ? (j['cook_run_s'] as num).round()
        : cur.cookRunS,
    totalRunS: j['total_run_s'] is num
        ? (j['total_run_s'] as num).round()
        : cur.totalRunS,
  );
}

/// Command keys that [applySettingsFromLive] shows and the controller echoes
/// on `cst/live`. A change to one of these is held until the echo arrives.
const kHeldSettingKeys = <String>{
  'brightness_pct',
  'tz_id',
  'relight_f',
  'chamber_cal_offset_f',
  'firepot_tc',
  'resume_power_loss',
  'resume_max_s',
  'cook_diag',
  'pellet_warn_pct',
  'pellet_empty_mm',
  'pellet_full_mm',
  'pellet_tof_enabled',
  'units_f',
  'childproof_enabled',
  'childproof_idle_min',
};