/// Phone-local chamber temperature samples for the home graph.
class TempHistory {
  TempHistory({this.maxSamples = 1800});

  final int maxSamples;
  final List<({DateTime at, double f})> _samples = [];

  List<({DateTime at, double f})> get samples => List.unmodifiable(_samples);

  DateTime? get firstAt => _samples.isEmpty ? null : _samples.first.at;

  double? get lastF => _samples.isEmpty ? null : _samples.last.f;

  double? lastFAtOrBefore(DateTime end) {
    for (var i = _samples.length - 1; i >= 0; i--) {
      if (!_samples[i].at.isAfter(end)) return _samples[i].f;
    }
    return null;
  }

  void push(double? chamberF, {bool force = false, DateTime? at}) {
    if (chamberF == null || chamberF.isNaN || !chamberF.isFinite) return;
    final now = at ?? DateTime.now();
    if (!force && at == null && _samples.isNotEmpty) {
      final last = _samples.last;
      final age = now.difference(last.at).inSeconds;
      final moved = (chamberF - last.f).abs();
      if (age < 1 && moved < 0.25) return;
    }
    _samples.add((at: now, f: chamberF));
    while (_samples.length > maxSamples) {
      _samples.removeAt(0);
    }
  }

  /// Nearest sample at or before [target], or linear interp between neighbors.
  double? valueAtTime(
    DateTime target, {
    Duration maxGap = const Duration(minutes: 3),
  }) {
    if (_samples.isEmpty) return null;
    ({DateTime at, double f})? before;
    ({DateTime at, double f})? after;
    for (final s in _samples) {
      if (!s.at.isAfter(target)) {
        if (before == null || s.at.isAfter(before.at)) before = s;
      }
      if (!s.at.isBefore(target)) {
        if (after == null || s.at.isBefore(after.at)) after = s;
      }
    }
    if (before != null && after != null && before.at == after.at) {
      return before.f;
    }
    if (before != null && after != null) {
      final span = after.at.difference(before.at);
      if (span > maxGap) return before.f;
      final t =
          target.difference(before.at).inMilliseconds / span.inMilliseconds;
      return before.f + (after.f - before.f) * t.clamp(0.0, 1.0);
    }
    final pick = before ?? after;
    if (pick == null) return null;
    if (target.difference(pick.at).abs() > maxGap) return null;
    return pick.f;
  }

  void clear() => _samples.clear();

  void sortSamplesByTime() {
    _samples.sort((a, b) => a.at.compareTo(b.at));
  }

  /// Slide every timestamp forward so a finished cook stays glued to now.
  void shift(Duration by) {
    if (by == Duration.zero || _samples.isEmpty) return;
    for (var i = 0; i < _samples.length; i++) {
      final s = _samples[i];
      _samples[i] = (at: s.at.add(by), f: s.f);
    }
  }

  /// Samples whose timestamps fall in `(end - window, end]`.
  List<({DateTime at, double value})> samplesInWindow(
    Duration window,
    DateTime end,
  ) {
    final cutoff = end.subtract(window);
    final out = <({DateTime at, double value})>[];
    for (final s in _samples) {
      if (s.at.isBefore(cutoff) || s.at.isAfter(end)) continue;
      out.add((at: s.at, value: s.f));
    }
    return out;
  }

  ({double min, double max}) yRangeForWindow(
    Duration window, {
    DateTime? end,
    double floor = 0,
    double emptyMin = 150,
    double emptyMax = 300,
    bool includeZero = false,
  }) {
    final viewEnd = end ?? DateTime.now();
    final cutoff = viewEnd.subtract(window);
    var min = double.infinity;
    var max = double.negativeInfinity;
    for (final s in _samples) {
      if (s.at.isBefore(cutoff) || s.at.isAfter(viewEnd)) continue;
      if (s.f < min) min = s.f;
      if (s.f > max) max = s.f;
    }
    if (!min.isFinite || !max.isFinite) {
      return (min: emptyMin, max: emptyMax);
    }
    final pad = ((max - min) * 0.1).clamp(5.0, 25.0);
    var lo = min - pad;
    var hi = max + pad;
    if (lo < floor) lo = floor;
    if (includeZero) {
      if (lo > 0) lo = 0;
      if (hi < 0) hi = 0;
    }
    if (hi <= lo) hi = lo + 10;
    return (min: lo, max: hi);
  }
}
