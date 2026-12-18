/// Shared X-axis ticks for the chamber graphs: time increases left to
/// right, the rightmost tick is 'now' (when the view ends at now).
/// Units adapt: seconds for spans under 2 min, minutes otherwise (hours
/// for very long spans). Duplicate labels are dropped.
class TimeTick {
  const TimeTick(this.fromRight, this.label);

  /// 0 = right edge, 1 = left edge.
  final double fromRight;
  final String label;
}

const _stepsSec = <int>[
  5,
  10,
  15,
  20,
  30,
  60,
  120,
  300,
  600,
  900,
  1200,
  1800,
  3600,
  7200,
  14400,
  21600,
  28800,
];

List<TimeTick> timeTicks(
  Duration window,
  Duration endAgo, {
  DateTime? elapsedOrigin,
  DateTime? viewEnd,
}) {
  final winS = window.inMilliseconds / 1000.0;
  if (winS <= 0) return const [];
  final step = _stepsSec.firstWhere(
    (s) => winS / s <= 5,
    orElse: () => _stepsSec.last,
  );
  final useSec = winS < 120;
  final endS = endAgo.inMilliseconds / 1000.0;
  final out = <TimeTick>[];
  final seen = <String>{};
  for (var o = 0.0; o <= winS + 1e-6; o += step) {
    final ago = o + endS;
    String label;
    if (elapsedOrigin != null && viewEnd != null) {
      final at = viewEnd.subtract(Duration(milliseconds: (ago * 1000).round()));
      label = _elapsedCookLabel(at.difference(elapsedOrigin));
    } else if (ago < step / 2) {
      label = 'now';
    } else if (useSec) {
      label = '-${ago.round()}s';
    } else if (ago >= 7200) {
      label = '-${(ago / 3600).round()}h';
    } else {
      label = '-${(ago / 60).round()}m';
    }
    if (!seen.add(label)) continue;
    out.add(TimeTick(o / winS, label));
  }
  return out;
}

/// Cook elapsed from the start of a finished demo, left to right: 0h ... 16h.
String _elapsedCookLabel(Duration elapsed) {
  var sec = elapsed.inSeconds;
  if (sec < 45) return '0h';
  final nearestH = (sec / 3600).round();
  if (nearestH >= 1 && (sec - nearestH * 3600).abs() <= 90) {
    return '${nearestH}h';
  }
  if (sec < 3600) return '${(sec / 60).round()}m';
  final h = sec ~/ 3600;
  final m = ((sec % 3600) / 60).round();
  if (m == 0) return '${h}h';
  return '${h}h ${m}m';
}
