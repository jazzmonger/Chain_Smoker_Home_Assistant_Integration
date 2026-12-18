import 'all_temps_probe_labels.dart';

/// Stable probe ids for All Temps keys, palette, and history.
abstract final class AllTempsProbeIdentity {
  static String canonicalProbeId(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return t;
    if (AllTempsProbeLabels.looksLikeMac(t)) {
      return t.toUpperCase();
    }
    return t.toLowerCase();
  }

  static String cloudHistoryKey(String probeId) =>
      'cloud:${canonicalProbeId(probeId)}';

  static String localHistoryKey(String probeId) =>
      'local:${canonicalProbeId(probeId)}';

  static String? canonicalFromHistoryKey(String key) {
    if (key.startsWith('cloud:')) {
      return canonicalProbeId(key.substring(6));
    }
    if (key.startsWith('local:')) {
      return canonicalProbeId(key.substring(6));
    }
    return null;
  }

  static Set<String> normalizeHistoryKeySet(Iterable<String> keys) {
    final out = <String>{};
    for (final k in keys) {
      if (k == 'chamber' || k == 'firepot' || k == 'set') {
        out.add(k);
        continue;
      }
      var canon = canonicalFromHistoryKey(k);
      if (canon == null) {
        final trimmed = k.trim();
        if (AllTempsProbeLabels.looksLikeMac(trimmed)) {
          canon = canonicalProbeId(trimmed);
        } else {
          continue;
        }
      }
      out.add(
        k.startsWith('local:')
            ? localHistoryKey(canon)
            : cloudHistoryKey(canon),
      );
    }
    return out;
  }

  /// One normalized history key, or null when [key] is not a known series id.
  static String? normalizeHistoryKey(String key) {
    final out = normalizeHistoryKeySet([key]);
    if (out.isEmpty) return null;
    return out.first;
  }

  /// True when [palette] already includes this series (after key normalize).
  static bool paletteContainsKey(Set<String> palette, String key) {
    final want = normalizeHistoryKey(key);
    if (want == null) return palette.contains(key);
    return normalizeHistoryKeySet(palette).contains(want);
  }

  /// Add or remove [key] from [palette] using normalized ids only.
  static Set<String> withPaletteKey(
    Set<String> palette,
    String key, {
    required bool included,
  }) {
    final out = Set<String>.from(normalizeHistoryKeySet(palette));
    final want = normalizeHistoryKey(key) ?? key;
    out.removeWhere((e) {
      final n = normalizeHistoryKey(e);
      return n != null && n == want;
    });
    if (included) out.add(want);
    return out;
  }

  static bool paletteContainsCanonical(Set<String> palette, String canon) {
    for (final k in palette) {
      if (canonicalFromHistoryKey(k) == canon) return true;
    }
    return false;
  }

  static String friendlyLabelForHistoryKey(String key) {
    switch (key) {
      case 'chamber':
        return 'Chamber';
      case 'firepot':
        return 'FirePot';
      case 'set':
        return 'Set';
    }
    if (key.startsWith('local:') || key.startsWith('cloud:')) {
      final id = key.substring(key.indexOf(':') + 1);
      return AllTempsProbeLabels.displayLabel(id: id, label: '');
    }
    return key;
  }
}
