/// Sanitize panel status strings against cook fields on `cst/live`.
abstract final class GrillLiveStatus {
  static const phoneIdleReady = 'Ready';

  static bool liveCookActive(Map<String, dynamic> j) {
    // Prime / manual utilities run while cook is Off (go=false). Check them
    // before the Off short-circuit so "Priming 30s" is not wiped to Ready.
    if (_liveBool(j, 'prime_active') == true) return true;
    if (_liveBool(j, 'manual_auger') == true) return true;
    if (_liveBool(j, 'manual_hotrod') == true) return true;
    if (_liveBool(j, 'manual_fan') == true) return true;
    final go = _liveBool(j, 'go');
    if (go == false) return false;
    final mode = j['cook_mode']?.toString();
    if (mode == 'Off') return false;
    if (go == true) return true;
    if (_liveBool(j, 'lighting') == true) return true;
    if (_liveBool(j, 'relighting') == true) return true;
    return false;
  }

  static bool isStaleCookPhaseStatusWhenOff(String t) {
    final lower = t.trim().toLowerCase();
    if (lower.contains('ready')) return false;
    if (lower.contains('cooldown') || lower.contains('fan on')) return false;
    if (lower.startsWith('connecting') || lower.contains('wi-fi')) return false;
    if (isSensorFaultStatus(t)) return false;
    return lower.startsWith('loading pellets') ||
        lower == 'lighting' ||
        lower.startsWith('relight') ||
        lower == 'heating' ||
        lower == 'smoking' ||
        lower.startsWith('priming') ||
        lower.contains("didn't confirm") ||
        lower.contains('did not confirm');
  }

  static bool isSensorFaultStatus(String t) {
    return t.trim().toLowerCase().contains('sensor fault');
  }

  /// True when the firepot probe is reporting a usable temperature.
  /// The controller refuses to turn the firepot sensor on without this.
  static bool firepotHasActualReading(double? firepotF) {
    return firepotF != null &&
        firepotF.isFinite &&
        firepotF > 0 &&
        firepotF < 1200;
  }

  /// Live JSON uses chamber_f / firepot_f -1 when that probe is invalid.
  static bool liveChamberSensorOk(Map<String, dynamic> j) {
    final v = j['chamber_f'];
    if (v is num) return v >= 0;
    return false;
  }

  static bool liveFirepotSensorOk(Map<String, dynamic> j) {
    if (j.containsKey('firepot_tc')) {
      final tc = _liveBool(j, 'firepot_tc');
      if (tc == false) return true;
    }
    final v = j['firepot_f'];
    if (v is num) return v >= 0;
    return false;
  }

  /// Retained MQTT can still say fault after probes recover; clear only then.
  static bool isStaleSensorFaultWhenOff(String status, Map<String, dynamic> live) {
    final lower = status.trim().toLowerCase();
    final chamberOk = liveChamberSensorOk(live);
    final firepotOk = liveFirepotSensorOk(live);
    if (lower.contains('chamber and firepot')) {
      return chamberOk && firepotOk;
    }
    if (lower.contains('chamber')) {
      return chamberOk;
    }
    if (lower.contains('firepot')) {
      return firepotOk;
    }
    return chamberOk && firepotOk;
  }

  static String phoneStatusFromLive(
    String raw, {
    required Map<String, dynamic> live,
    String previous = '',
  }) {
    var t = raw.trim();
    if (t.isEmpty) return previous;
    if (!liveCookActive(live)) {
      if (isSensorFaultStatus(t)) {
        if (isStaleSensorFaultWhenOff(t, live)) {
          return phoneIdleReady;
        }
        return t;
      }
      if (isStaleCookPhaseStatusWhenOff(t)) {
        return phoneIdleReady;
      }
    }
    return t;
  }

  /// Controller sends "Cooldown 590s". The status line shows minutes:seconds.
  static final RegExp _cooldownSeconds = RegExp(r'^Cooldown (\d+)s$');

  static String cooldownClock(String raw) {
    final t = raw.trim();
    final m = _cooldownSeconds.firstMatch(t);
    if (m == null) return raw;
    final total = int.tryParse(m.group(1)!) ?? 0;
    final mins = total ~/ 60;
    final secs = (total % 60).toString().padLeft(2, '0');
    return 'Cooldown $mins:$secs';
  }

  static bool? _liveBool(Map<String, dynamic> j, String key) {
    final v = j[key];
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final t = v.trim().toLowerCase();
      if (t == 'true' || t == '1') return true;
      if (t == 'false' || t == '0') return false;
    }
    return null;
  }
}