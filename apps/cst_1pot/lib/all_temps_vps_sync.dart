import 'dart:async';

import 'all_temps_probe_identity.dart';
import 'all_temps_probe_labels.dart';
import 'controller_registry.dart';
import 'models/live_probes.dart';
import 'portal_api.dart';
import 'setpoint_history.dart';
import 'temp_history.dart';

/// Backfill and live fallbacks from VPS All Temps (chamber, set, bound probes).
class AllTempsVpsSync {
  AllTempsVpsSync({
    PortalApi? api,
    this.period = const Duration(seconds: 90),
  }) : _api = api ?? PortalApi();

  final PortalApi _api;

  /// HA panel: read All Temps through Home Assistant (no portal session in the
  /// browser, and the portal blocks cross-origin calls).
  Future<Map<String, dynamic>?> Function(bool refresh)? fetcher;
  final Duration period;
  Timer? _timer;

  final Map<String, TempHistory> _store = {};
  final List<void Function()> _listeners = [];
  final List<TempHistory> _chamberHists = [];
  final List<TempHistory> _setHists = [];
  final List<TempHistory> _firepotHists = [];
  final Map<String, List<TempHistory>> _localProbeHists = {};
  Map<String, dynamic>? _lastPayload;

  List<LiveProbeReading> cloudProbes = const [];
  double? chamberF;
  double? setpointF;
  double? firepotF;
  bool cookActive = false;
  List<DateTime> doorOpens = const [];
  int? _probeGraphBackfillSessionId;
  String _appliedDeviceId = '';

  void addListener(void Function() listener) {
    if (!_listeners.contains(listener)) _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void attachChamberHistory(TempHistory history) {
    if (!_chamberHists.contains(history)) _chamberHists.add(history);
    _replayLastPayload();
  }

  void detachChamberHistory(TempHistory history) {
    _chamberHists.remove(history);
  }

  void attachSetpointHistory(TempHistory history) {
    if (!_setHists.contains(history)) _setHists.add(history);
    _replayLastPayload();
  }

  void detachSetpointHistory(TempHistory history) {
    _setHists.remove(history);
  }

  void attachFirepotHistory(TempHistory history) {
    if (!_firepotHists.contains(history)) _firepotHists.add(history);
    _replayLastPayload();
  }

  void attachLocalProbeHistory(String key, TempHistory history) {
    final bucket = _localProbeHists.putIfAbsent(key, () => <TempHistory>[]);
    if (!bucket.contains(history)) bucket.add(history);
    _replayLastPayload();
  }

  void detachLocalProbeHistory(String key, TempHistory history) {
    _localProbeHists[key]?.remove(history);
  }

  void _replayLastPayload() {
    final payload = _lastPayload;
    if (payload == null) return;
    unawaited(_applyAllTempsPayload(payload, forceRefresh: false));
  }

  void detachFirepotHistory(TempHistory history) {
    _firepotHists.remove(history);
  }

  void _notifyListeners() {
    for (final listener in _listeners) {
      listener();
    }
  }

  /// One poll loop for Control + Temps chamber/set/fire backfill.
  void start() {
    if (_timer != null) return;
    unawaited(_fetch());
    _timer = Timer.periodic(period, (_) => unawaited(_fetch()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _listeners.clear();
    _chamberHists.clear();
    _setHists.clear();
    _firepotHists.clear();
    _localProbeHists.clear();
    _lastPayload = null;
  }

  Future<bool> refreshNow({bool forceRefresh = false}) =>
      _fetch(forceRefresh: forceRefresh);

  TempHistory historyFor(String key) {
    final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(key);
    if (canon != null) {
      key = AllTempsProbeIdentity.cloudHistoryKey(canon);
    }
    return _store.putIfAbsent(key, TempHistory.new);
  }

  TempHistory? tryHistory(String key) => _store[key];

  Future<bool> _fetch({bool forceRefresh = false}) async {
    try {
      final viaHa = fetcher;
      Map<String, dynamic>? haPayload;
      var deviceId = '';
      if (viaHa != null) {
        haPayload = await viaHa(forceRefresh);
        if (haPayload == null) return false;
        deviceId = (haPayload['device_id'] ?? '').toString().trim();
      } else {
        await ControllerRegistry.instance.ensureLoaded();
        deviceId = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
      }
      if (deviceId.isEmpty) return false;
      if (_appliedDeviceId.isNotEmpty &&
          _appliedDeviceId.toLowerCase() != deviceId.toLowerCase()) {
        _appliedDeviceId = deviceId;
        final notify = cloudProbes.isNotEmpty || doorOpens.isNotEmpty;
        cloudProbes = const [];
        doorOpens = const [];
        if (notify) _notifyListeners();
      }
      final payload = haPayload ??
          await _api.fetchAllTemps(
            deviceId,
            refresh: forceRefresh,
          );
      if (payload == null) return false;
      final owner = (payload['device_id'] ?? '').toString().trim();
      if (owner.isNotEmpty && owner.toLowerCase() != deviceId.toLowerCase()) {
        return false;
      }
      _appliedDeviceId = deviceId;
      _lastPayload = Map<String, dynamic>.from(payload);
      return await _applyAllTempsPayload(
        payload,
        forceRefresh: forceRefresh,
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> _applyAllTempsPayload(
    Map<String, dynamic> payload, {
    required bool forceRefresh,
  }) async {
    var changed = false;

    cookActive = payload['cook_active'] == true;

    final pit = payload['chamber_f'];
    if (pit is num) {
      final v = pit.toDouble();
      chamberF = v > 0 && v < 1200 ? v : null;
      changed = true;
    }
    final set = payload['setpoint_f'];
    if (set is num && isValidCookSetpointF(set)) {
      setpointF = set.toDouble();
      changed = true;
    }
    final fp = payload['firepot_f'];
    if (fp is num) {
      final v = fp.toDouble();
      firepotF = v >= 0 && v < 1200 ? v : null;
      changed = true;
    }

    final chamberPts = payload['chamber_points'];
    if (chamberPts is List && _chamberHists.isNotEmpty) {
      for (final hist in _chamberHists) {
        final merged = _mergePoints(hist, chamberPts);
        if (merged) {
          hist.sortSamplesByTime();
        }
        changed = merged || changed;
      }
    }
    final setPts = payload['setpoint_points'];
    if (setPts is List && _setHists.isNotEmpty) {
      for (final hist in _setHists) {
        final merged = _mergePoints(hist, setPts, setpoint: true);
        if (merged) {
          hist.sortSamplesByTime();
        }
        changed = merged || changed;
      }
    }
    final doorRaw = payload['door_events'];
    if (doorRaw is List) {
      final next = <DateTime>[];
      for (final item in doorRaw) {
        if (item is! num) continue;
        next.add(
          DateTime.fromMillisecondsSinceEpoch(item.round(), isUtc: true).toLocal(),
        );
      }
      if (!_sameDoorOpens(doorOpens, next)) {
        doorOpens = List<DateTime>.unmodifiable(next);
        changed = true;
      }
    }

    final firepotPts = payload['firepot_points'];
    if (firepotPts is List && _firepotHists.isNotEmpty) {
      for (final hist in _firepotHists) {
        final merged = _mergePoints(hist, firepotPts);
        if (merged) {
          hist.sortSamplesByTime();
        }
        changed = merged || changed;
      }
    }

    final chamberNeedGraph = _chamberHists.isNotEmpty &&
        (chamberPts is! List || chamberPts.isEmpty);
    final firepotNeedGraph = _firepotHists.isNotEmpty &&
        (firepotPts is! List || firepotPts.isEmpty);
    final setNeedGraph =
        _setHists.isNotEmpty && (setPts is! List || setPts.isEmpty);
    final rawSessionId = payload['session_id'];
  final sessionId = rawSessionId is int
      ? rawSessionId
      : rawSessionId is num
          ? rawSessionId.round()
          : null;
    if (sessionId != null &&
        (chamberNeedGraph || firepotNeedGraph || setNeedGraph)) {
      changed = await _mergeCookSessionGraph(
            sessionId,
            chamber: chamberNeedGraph,
            firepot: firepotNeedGraph,
            setpoint: setNeedGraph,
          ) ||
          changed;
    }

    final probes = payload['probes'];
    // Empty is a real answer: this controller has no integration probes.
    // Keeping the previous list painted Bench 1's Meater onto Jeff's Traeger.
    final parsed = probes is List ? _parseVpsProbes(probes) : null;
    if (parsed != null && !_sameProbeList(cloudProbes, parsed)) {
      cloudProbes = parsed;
      changed = true;
    }
    if (probes is List) {
      for (final item in probes) {
        if (item is! Map) continue;
        final rawId = (item['id'] ?? item['probe_id'] ?? '').toString().trim();
        if (rawId.isEmpty) continue;
        final key = AllTempsProbeIdentity.cloudHistoryKey(rawId);
        _migrateHistoryBucket(rawId, key);
        final hist = _store.putIfAbsent(key, TempHistory.new);
        final points = item['points'];
        if (points is List) {
          changed = _mergePoints(hist, points) || changed;
        }
      }
    }

    final probePointsById = payload['probe_points_by_id'];
    if (probePointsById is Map) {
      changed = _mergeProbePointsById(probePointsById) || changed;
    }

    final localProbePoints = payload['local_probe_points'];
    if (localProbePoints is Map) {
      changed = _mergeLocalProbePoints(localProbePoints) || changed;
    }

    if (sessionId != null &&
        parsed != null &&
        _probesNeedHistoryBackfill(parsed) &&
        (forceRefresh || sessionId != _probeGraphBackfillSessionId)) {
      final deviceId =
          ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
      if (deviceId.isNotEmpty) {
        final merged = await _mergeMeatProbesGraph(deviceId);
        if (merged) {
          _probeGraphBackfillSessionId = sessionId;
        }
        changed = merged || changed;
      }
    }

    if (changed || forceRefresh) _notifyListeners();
    if (forceRefresh && !changed && !_payloadHasBackfillData(payload)) {
      return false;
    }
    return true;
  }

  bool _payloadHasBackfillData(Map<String, dynamic> payload) {
    bool listHasPts(String key) {
      final raw = payload[key];
      return raw is List && raw.isNotEmpty;
    }

    if (listHasPts('chamber_points') ||
        listHasPts('setpoint_points') ||
        listHasPts('firepot_points')) {
      return true;
    }
    final probes = payload['probes'];
    if (probes is! List || probes.isEmpty) return false;
    for (final item in probes) {
      if (item is! Map) continue;
      final points = item['points'];
      if (points is List && points.isNotEmpty) return true;
      final min = item['min_temp_f'];
      if (min is num) return true;
    }
    return false;
  }

  Future<bool> _mergeCookSessionGraph(
    int sessionId, {
    required bool chamber,
    required bool firepot,
    required bool setpoint,
  }) async {
    final graph = await _api.fetchCookSessionGraph(sessionId);
    if (graph == null) return false;
    final samples = graph['samples'];
    if (samples is! List) return false;
    var changed = false;
    for (final row in samples) {
      if (row is! Map) continue;
      final t = row['t'];
      if (t is! num) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(t.round(), isUtc: true)
          .toLocal();
      if (chamber) {
        final pit = row['pit_f'];
        if (pit is num) {
          for (final hist in _chamberHists) {
            if (hist.mergeSampleIfMissing(at, pit.toDouble())) {
              changed = true;
            }
          }
        }
      }
      if (setpoint) {
        final sp = row['setpoint_f'];
        if (sp is num && isValidCookSetpointF(sp)) {
          for (final hist in _setHists) {
            if (hist.mergeSampleIfMissing(at, sp.toDouble())) {
              changed = true;
            }
          }
        }
      }
      if (firepot) {
        final tc1c = row['tc1_c'];
        if (tc1c is num) {
          final f = tc1c.toDouble() * 1.8 + 32.0;
          if (f >= 0 && f < 1200) {
            for (final hist in _firepotHists) {
              if (hist.mergeSampleIfMissing(at, f)) {
                changed = true;
              }
            }
          }
        }
      }
    }
    if (changed) {
      for (final hist in _chamberHists) {
        hist.sortSamplesByTime();
      }
      for (final hist in _setHists) {
        hist.sortSamplesByTime();
      }
      for (final hist in _firepotHists) {
        hist.sortSamplesByTime();
      }
    }
    return changed;
  }

  bool _mergeLocalProbePoints(Map localProbePoints) {
    var changed = false;
    for (final entry in localProbePoints.entries) {
      final key = entry.key.toString().trim();
      final points = entry.value;
      if (key.isEmpty || points is! List || points.isEmpty) continue;
      final histories = _localProbeHists[key];
      if (histories == null || histories.isEmpty) continue;
      for (final hist in histories) {
        final merged = _mergePoints(hist, points);
        if (merged) hist.sortSamplesByTime();
        changed = merged || changed;
      }
    }
    return changed;
  }

  bool _mergeProbePointsById(Map probePointsById) {
    var changed = false;
    for (final entry in probePointsById.entries) {
      final rawId = entry.key.toString().trim();
      if (rawId.isEmpty) continue;
      final points = entry.value;
      if (points is! List || points.isEmpty) continue;
      final key = AllTempsProbeIdentity.cloudHistoryKey(rawId);
      _migrateHistoryBucket(rawId, key);
      final hist = _store.putIfAbsent(key, TempHistory.new);
      changed = _mergePoints(hist, points) || changed;
    }
    return changed;
  }

  bool _probesNeedHistoryBackfill(List<LiveProbeReading> parsed) {
    if (parsed.isEmpty) return false;
    for (final p in parsed) {
      final key = AllTempsProbeIdentity.cloudHistoryKey(p.id);
      final hist = _store[key];
      if (hist == null || hist.samples.length < 2) {
        return true;
      }
    }
    return false;
  }

  Future<bool> _mergeMeatProbesGraph(String deviceId) async {
    final graph = await _api.fetchMeatProbesGraph(deviceId);
    if (graph == null) return false;
    final probes = graph['probes'];
    if (probes is! List) return false;
    var changed = false;
    for (final item in probes) {
      if (item is! Map) continue;
      final rawId = (item['id'] ?? item['probe_id'] ?? '').toString().trim();
      if (rawId.isEmpty) continue;
      final points = item['points'];
      if (points is! List || points.isEmpty) continue;
      final key = AllTempsProbeIdentity.cloudHistoryKey(rawId);
      _migrateHistoryBucket(rawId, key);
      final hist = _store.putIfAbsent(key, TempHistory.new);
      changed = _mergePoints(hist, points) || changed;
    }
    return changed;
  }

  bool _mergePoints(TempHistory hist, List points, {bool setpoint = false}) {
    var changed = false;
    for (final pt in points) {
      if (pt is! List || pt.length < 2) continue;
      final ms = pt[0];
      final temp = pt[1];
      if (ms is! num || temp is! num) continue;
      if (setpoint && !isValidCookSetpointF(temp)) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(ms.round(), isUtc: true)
          .toLocal();
      if (hist.mergeSampleIfMissing(at, temp.toDouble())) changed = true;
    }
    return changed;
  }

  void _migrateHistoryBucket(String rawId, String canonicalKey) {
    final aliases = <String>{
      'cloud:$rawId',
      'cloud:${rawId.toLowerCase()}',
      'cloud:${rawId.toUpperCase()}',
      if (AllTempsProbeLabels.looksLikeMac(rawId))
        'cloud:${rawId.toUpperCase()}',
    };
    for (final old in aliases) {
      if (old == canonicalKey) continue;
      final src = _store.remove(old);
      if (src == null) continue;
      final dest = _store.putIfAbsent(canonicalKey, () => src);
      if (identical(dest, src)) continue;
      for (final sample in src.samples) {
        dest.mergeSampleIfMissing(sample.at, sample.f);
      }
    }
  }

  List<LiveProbeReading> _parseVpsProbes(Object? raw) {
    if (raw is! List) return const [];
    final byCanon = <String, LiveProbeReading>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final rawId = (item['probe_id'] ?? item['id'] ?? '').toString().trim();
      if (rawId.isEmpty) continue;
      final canon = AllTempsProbeIdentity.canonicalProbeId(rawId);
      final label = AllTempsProbeLabels.displayLabel(
        id: rawId,
        label: (item['label'] ?? '').toString().trim(),
      );
      double? tempF;
      final min = item['min_temp_f'];
      if (min is num) tempF = min.toDouble();
      final sensors = <LiveProbeSensorReading>[];
      final sens = item['sensors'];
      if (sens is List) {
        for (final s in sens) {
          if (s is! Map) continue;
          final tf = s['temp_f'];
          sensors.add(
            LiveProbeSensorReading(
              number: (s['number'] ?? '').toString(),
              label: (s['label'] ?? '').toString(),
              tempF: tf is num ? tf.toDouble() : null,
            ),
          );
        }
      }
      if (tempF == null && sensors.isNotEmpty) {
        final temps = sensors.map((e) => e.tempF).whereType<double>().toList();
        if (temps.isNotEmpty) {
          tempF = temps.reduce((a, b) => a < b ? a : b);
        }
      }
      final interval = item['transmit_interval_s'];
      final stamp = item['last_updated_at'];
      final reading = LiveProbeReading(
        id: canon,
        label: label,
        tempF: tempF,
        colorHex: item['color']?.toString(),
        sensors: sensors,
        provider: item['provider']?.toString(),
        lastUpdated: stamp is String ? DateTime.tryParse(stamp)?.toUtc() : null,
        transmitIntervalS: interval is num ? interval.toDouble() : null,
      );
      byCanon[canon] =
          reading.thermoworksStale ? reading.withoutLiveTemp() : reading;
    }
    final out = byCanon.values.toList()
      ..sort((a, b) => a.label.compareTo(b.label));
    return out;
  }

  bool _sameDoorOpens(List<DateTime> a, List<DateTime> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _sameProbeList(List<LiveProbeReading> a, List<LiveProbeReading> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (AllTempsProbeIdentity.canonicalProbeId(a[i].id) !=
          AllTempsProbeIdentity.canonicalProbeId(b[i].id)) {
        return false;
      }
      if (a[i].label != b[i].label) return false;
      if (a[i].tempF != b[i].tempF) return false;
    }
    return true;
  }
}

extension _TempHistoryMerge on TempHistory {
  bool mergeSampleIfMissing(DateTime at, double f) {
    for (final s in samples) {
      if ((s.at.difference(at).inSeconds).abs() < 45 &&
          (s.f - f).abs() < 0.6) {
        return false;
      }
    }
    push(f, at: at, force: true);
    return true;
  }
}
