/// Helpers for the cook setpoint history series.
///
/// Setpoint samples are a step series: hold the last value, never ramp.
/// Live `DeviceState.setpointF` defaults to 225 before the first snapshot.
/// Recording that placeholder next to a real 265 F cook, then averaging both
/// into one graph pixel, paints a fake dip near 245 F.
library;

const double kMinCookSetpointF = 1;
const double kMaxCookSetpointF = 1200;
const double kSetpointSpikeAgreeF = 0.6;

/// True when [tempF] can be a smoker set temperature.
bool isValidCookSetpointF(num? tempF) {
  if (tempF == null) return false;
  final v = tempF.toDouble();
  if (!v.isFinite) return false;
  return v >= kMinCookSetpointF && v < kMaxCookSetpointF;
}

/// Live setpoint to record, or null when the snapshot is missing or a placeholder.
double? liveSetpointSampleF({
  required bool grillDataLive,
  required Map<String, dynamic>? live,
  double? fallbackF,
}) {
  if (!grillDataLive) return null;
  final raw = live == null ? null : live['setpoint_f'];
  if (raw is num && isValidCookSetpointF(raw)) return raw.toDouble();
  if (isValidCookSetpointF(fallbackF)) return fallbackF;
  return null;
}

/// Drop invalid points and isolated one-sample spikes.
///
/// A real setpoint change stays at the new value. A single bad sample that
/// jumps away and then returns is removed.
List<({DateTime at, double f})> sanitizeSetpointSamples(
  Iterable<({DateTime at, double f})> samples,
) {
  final kept = <({DateTime at, double f})>[
    for (final s in samples)
      if (isValidCookSetpointF(s.f)) (at: s.at, f: s.f),
  ];
  kept.sort((a, b) => a.at.compareTo(b.at));
  if (kept.length < 3) return kept;
  final out = <({DateTime at, double f})>[kept.first];
  for (var i = 1; i < kept.length - 1; i++) {
    final prev = kept[i - 1];
    final cur = kept[i];
    final next = kept[i + 1];
    final jumped = (cur.f - prev.f).abs() >= kSetpointSpikeAgreeF;
    final returned = (next.f - prev.f).abs() < kSetpointSpikeAgreeF;
    if (jumped && returned) continue;
    out.add(cur);
  }
  out.add(kept.last);
  return out;
}

/// Hold-last value at [target]. Setpoint does not interpolate between samples.
double? setpointAtTime(
  List<({DateTime at, double f})> samples,
  DateTime target,
) {
  double? last;
  for (final s in samples) {
    if (s.at.isAfter(target)) break;
    last = s.f;
  }
  return last;
}

/// Vertices for a step polyline in time/value space.
///
/// Each change emits a hold at the previous value, then the new value, so the
/// stroke stays flat and then jumps.
List<({DateTime at, double f})> setpointStepVertices(
  List<({DateTime at, double f})> samples,
) {
  if (samples.isEmpty) return const [];
  final out = <({DateTime at, double f})>[samples.first];
  for (var i = 1; i < samples.length; i++) {
    final prev = samples[i - 1];
    final cur = samples[i];
    if ((cur.f - prev.f).abs() >= 0.05) {
      out.add((at: cur.at, f: prev.f));
    }
    out.add(cur);
  }
  return out;
}
