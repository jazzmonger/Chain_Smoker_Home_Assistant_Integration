/// Preset time spans for the All Temps tab.
abstract final class AllTempsTimeWindows {
  static const labels = ['15m', '30m', '1h', '2h', '4h', '8h', '12h'];

  static const durations = <Duration>[
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(hours: 1),
    Duration(hours: 2),
    Duration(hours: 4),
    Duration(hours: 8),
    Duration(hours: 12),
  ];

  /// Shrink [preset] to recorded history when the cook is shorter than the
  /// chip (used by callers that want a fitted span). Longer history keeps
  /// the preset so 4h stays a true 4-hour scale.
  static Duration clampToHistory(Duration preset, DateTime? oldestSample) {
    if (oldestSample == null) return preset;
    final span = DateTime.now().difference(oldestSample);
    if (span >= preset) return preset;
    const minW = Duration(minutes: 1);
    if (span < minW) return preset < minW ? preset : minW;
    return span;
  }
}
