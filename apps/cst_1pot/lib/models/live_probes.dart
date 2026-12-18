import 'dart:ui';

/// One live meat / cloud probe reading for the Temps tab.
class LiveProbeReading {
  const LiveProbeReading({
    required this.id,
    required this.label,
    this.tempF,
    this.colorHex,
    this.sensors = const [],
    this.provider,
    this.lastUpdated,
    this.transmitIntervalS,
  });

  final String id;
  final String label;
  final double? tempF;
  final String? colorHex;
  final List<LiveProbeSensorReading> sensors;
  final String? provider;

  /// ThermoWorks last connection. Absent on Meater and FireBoard.
  final DateTime? lastUpdated;

  /// Device transmit cadence, seconds. Live window is three times this.
  final double? transmitIntervalS;

  /// ThermoWorks channel values stay in the cloud after the probe stops
  /// transmitting. Those are not a live reading.
  bool get thermoworksStale {
    if ((provider ?? '').toLowerCase() != 'thermoworks') return false;
    final at = lastUpdated;
    if (at == null) return true;
    final interval = transmitIntervalS;
    final window = (interval != null && interval > 0)
        ? Duration(milliseconds: (interval * 3 * 1000).round())
        : const Duration(minutes: 3);
    return DateTime.now().toUtc().difference(at.toUtc()) > window;
  }

  LiveProbeReading withProvider(String provider) {
    final next = LiveProbeReading(
      id: id,
      label: label,
      tempF: tempF,
      colorHex: colorHex,
      sensors: sensors,
      provider: provider,
      lastUpdated: lastUpdated,
      transmitIntervalS: transmitIntervalS,
    );
    return next.thermoworksStale ? next.withoutLiveTemp() : next;
  }

  LiveProbeReading withoutLiveTemp() {
    return LiveProbeReading(
      id: id,
      label: label,
      colorHex: colorHex,
      sensors: [
        for (final s in sensors)
          LiveProbeSensorReading(number: s.number, label: s.label),
      ],
      provider: provider,
      lastUpdated: lastUpdated,
      transmitIntervalS: transmitIntervalS,
    );
  }

  Color? get color {
    final hex = colorHex?.trim();
    if (hex == null || hex.isEmpty) return null;
    var h = hex.startsWith('#') ? hex.substring(1) : hex;
    if (h.length == 6) h = 'FF$h';
    if (h.length != 8) return null;
    final v = int.tryParse(h, radix: 16);
    if (v == null) return null;
    return Color(v);
  }
}

class LiveProbeSensorReading {
  const LiveProbeSensorReading({
    required this.number,
    required this.label,
    this.tempF,
  });

  final String number;
  final String label;
  final double? tempF;
}

/// Parsed MQTT payload on `telemetry/probes/local`.
class ProbesLocalMqtt {
  const ProbesLocalMqtt({this.probes = const []});

  final List<LiveProbeReading> probes;

  static ProbesLocalMqtt? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final list = raw['probes'];
    if (list is! List) return const ProbesLocalMqtt();
    return ProbesLocalMqtt(probes: _parseProbeList(list));
  }
}

/// Parsed MQTT payload on `telemetry/probes/cloud`.
class ProbesCloudMqtt {
  const ProbesCloudMqtt({
    this.thermoworksLinked = false,
    this.thermoworksProbes = const [],
    this.meaterLinked = false,
    this.meaterProbes = const [],
    this.fireboardLinked = false,
    this.fireboardProbes = const [],
    this.typhurLinked = false,
    this.typhurProbes = const [],
  });

  final bool thermoworksLinked;
  final List<LiveProbeReading> thermoworksProbes;
  final bool meaterLinked;
  final List<LiveProbeReading> meaterProbes;
  final bool fireboardLinked;
  final List<LiveProbeReading> fireboardProbes;
  final bool typhurLinked;
  final List<LiveProbeReading> typhurProbes;

  static ProbesCloudMqtt? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final tw = raw['thermoworks'];
    final meater = raw['meater'];
    final fb = raw['fireboard'];
    final typhur = raw['typhur'];
    return ProbesCloudMqtt(
      thermoworksLinked: tw is Map && tw['linked'] == true,
      thermoworksProbes: tw is Map ? _providerProbes(tw) : const [],
      meaterLinked: meater is Map && meater['linked'] == true,
      meaterProbes: meater is Map ? _providerProbes(meater) : const [],
      fireboardLinked: fb is Map && fb['linked'] == true,
      fireboardProbes: fb is Map ? _providerProbes(fb) : const [],
      typhurLinked: typhur is Map && typhur['linked'] == true,
      typhurProbes: typhur is Map ? _providerProbes(typhur) : const [],
    );
  }
}

DateTime? _parseStamp(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim())?.toUtc();
}

List<LiveProbeReading> _providerProbes(Map tw) {
  final list = tw['probes'];
  if (list is! List) return const [];
  return _parseProbeList(list);
}

List<LiveProbeReading> _parseProbeList(List list) {
  final out = <LiveProbeReading>[];
  for (final item in list) {
    if (item is! Map) continue;
    final id = (item['probe_id'] ?? item['id'] ?? '').toString().trim();
    if (id.isEmpty) continue;
    final label = (item['label'] ?? id).toString().trim();
    double? tempF;
    final min = item['min_temp_f'];
    if (min is num) tempF = min.toDouble();
    final direct = item['temp_f'];
    if (direct is num) tempF = direct.toDouble();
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
    final reading = LiveProbeReading(
      id: id,
      label: label.isEmpty ? id : label,
      tempF: tempF,
      colorHex: item['color']?.toString(),
      sensors: sensors,
      provider: item['provider']?.toString(),
      lastUpdated: _parseStamp(item['last_updated_at']),
      transmitIntervalS: interval is num ? interval.toDouble() : null,
    );
    out.add(reading.thermoworksStale ? reading.withoutLiveTemp() : reading);
  }
  return out;
}

/// `meat_probes` array on cst/live (LAN).
List<LiveProbeReading> liveMeatProbesFromLiveJson(Map<String, dynamic> j) {
  final list = j['meat_probes'];
  if (list is! List) return const [];
  return _parseProbeList(list);
}
