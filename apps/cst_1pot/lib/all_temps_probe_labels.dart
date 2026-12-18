/// User-facing probe names on the All Temps tab.
abstract final class AllTempsProbeLabels {
  static const smokerInternal = 'Smoker Internal Temperature';

  static final _mac = RegExp(
    r'^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$',
  );

  static bool looksLikeMac(String s) {
    final t = s.trim();
    return t.isNotEmpty && _mac.hasMatch(t);
  }

  static bool isSmokerInternalLabel(String label) {
    final text = label.trim().toLowerCase();
    return text.contains('smoker internal') ||
        text.contains('internal temperature');
  }

  static String displayLabel({required String id, required String label}) {
    final trimmed = label.trim();
    // A gateway MAC is not a name. Keep the account name (Pit, Red-3, ...).
    if (trimmed.isNotEmpty && !looksLikeMac(trimmed)) {
      if (isSmokerInternalLabel(trimmed)) return smokerInternal;
      return stripRemoteWord(trimmed);
    }
    if (looksLikeMac(id)) return id.trim().toUpperCase();
    if (trimmed.isEmpty) return id;
    return stripRemoteWord(trimmed);
  }

  /// Pills never show the word remote. "remote-black" becomes "black".
  static String stripRemoteWord(String raw) {
    var s = raw.replaceAll(
      RegExp(r'(^|[\s_-])remote(?=$|[\s_-])', caseSensitive: false),
      ' ',
    );
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
    return s.trim();
  }
}
