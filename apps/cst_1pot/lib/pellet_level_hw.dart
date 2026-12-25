/// Whether this controller has a pellet-level (hopper ToF) sensor answering.
///
/// Prefer an explicit capability flag from the controller when one is present.
/// Otherwise a live hopper range means the sensor is on the bus. A hardware
/// revision alone does not show the pellet controls.
library;

import 'models/device_state.dart';

/// Current 1-Pot boards (Jeff's Treager / Shop Back) ship this revision and
/// do not have the hopper ToF sensor. Anything older is hidden too.
const kPelletLevelHwCutoff = '0.0.1beta_1';

/// First one present in live JSON wins. These are hardware-present flags, not
/// the user toggle `pellet_tof_enabled`.
const kPelletSensorFlagKeys = <String>[
  'pellet_sensor_installed',
  'pellet_sensor_present',
  'pellet_tof_installed',
  'has_pellet_sensor',
];

final _hwRe = RegExp(
  r'^(\d+)\.(\d+)\.(\d+)(?:(beta)_(\d+)|([a-z]))?$',
  caseSensitive: false,
);

const _stageLetter = 0;
const _stageBeta = 1;
const _stageFinal = 2;

bool? _boolish(Object? value) {
  if (value == null) return null;
  if (value is bool) return value;
  if (value is String) {
    final low = value.trim().toLowerCase();
    if (low == 'true' || low == '1' || low == 'yes' || low == 'on') return true;
    if (low == 'false' || low == '0' || low == 'no' || low == 'off') {
      return false;
    }
    return null;
  }
  if (value is num) {
    if (value == 1) return true;
    if (value == 0) return false;
  }
  return null;
}

/// Explicit hardware-present flag, or null when the grill did not send one.
bool? pelletSensorFlag(Map<String, dynamic>? data) {
  if (data == null) return null;
  for (final key in kPelletSensorFlagKeys) {
    if (!data.containsKey(key)) continue;
    final parsed = _boolish(data[key]);
    if (parsed != null) return parsed;
  }
  return null;
}

/// Sort key for a board revision, or null when the string is not a revision.
List<int>? hwRevisionSortKey(String? value) {
  final raw = (value ?? '').trim().toLowerCase();
  if (raw.isEmpty) return null;
  final match = _hwRe.firstMatch(raw);
  if (match == null || match.start != 0 || match.end != raw.length) {
    return null;
  }
  final major = int.parse(match.group(1)!);
  final minor = int.parse(match.group(2)!);
  final patch = int.parse(match.group(3)!);
  if (match.group(4) != null) {
    return [major, minor, patch, _stageBeta, int.parse(match.group(5)!)];
  }
  final letter = match.group(6);
  if (letter != null) {
    return [major, minor, patch, _stageLetter, letter.codeUnitAt(0) - 96];
  }
  return [major, minor, patch, _stageFinal, 0];
}

int _cmp(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    final d = a[i] - b[i];
    if (d != 0) return d;
  }
  return 0;
}

/// True when [value] is a parseable revision strictly newer than [cutoff].
bool hwRevisionNewerThan(
  String? value, {
  String cutoff = kPelletLevelHwCutoff,
}) {
  final have = hwRevisionSortKey(value);
  final limit = hwRevisionSortKey(cutoff);
  if (have == null || limit == null) return false;
  return _cmp(have, limit) > 0;
}

/// A hopper range the controller accepts. Negative means no reading.
bool pelletLiveRangeMm(double? mm) =>
    mm != null && mm.isFinite && mm >= 0 && mm < 8190;

/// Utilities status. On and Off only while the hopper is answering.
String pelletLevelStatus(DeviceState s) {
  if (!pelletLiveRangeMm(s.pelletDistanceMm)) return 'Not available';
  return s.pelletTofEnabled ? 'On' : 'Off';
}

/// Whether pellet-level UI should be shown for this grill.
///
/// An explicit flag wins. `false` hides the home bar and label even if a
/// leftover range is still in memory. Otherwise a live hopper range is the
/// sensor. A missing flag and no range hides the section. The hardware
/// revision itself is not a sensor.
bool pelletLevelHardwareAvailable({
  String? hwRevision,
  bool? sensorPresent,
  double? distanceMm,
}) {
  if (sensorPresent != null) return sensorPresent;
  return pelletLiveRangeMm(distanceMm);
}

/// Convenience for [DeviceState] after live settings have been merged.
bool pelletLevelHardwareAvailableFor(DeviceState s) =>
    pelletLevelHardwareAvailable(
      hwRevision: s.hwRevision,
      sensorPresent: s.pelletSensorInstalled,
      distanceMm: s.pelletDistanceMm,
    );