import 'lan_host.dart';

/// Build per-controller LAN hostnames: `{slug}-cst1pot-{5hexMac}.local`.
abstract final class SmokerHostname {
  /// Lowercase on the wire (firmware lowercases CFG LAN_HOST).
  static const hostMarker = 'cst1pot';

  /// Shown in setup UI.
  static const hostMarkerDisplay = 'CST1POT';

  static final RegExp _advertSuffix = RegExp(
    r'^CST1Pot-([0-9A-Fa-f]{4,5})$',
    caseSensitive: false,
  );

  /// Five hex digits from BLE advert when firmware advertises CST1Pot-XXXXX.
  static String? macSuffix5FromAdvert(String bleAdvertName) {
    final m = _advertSuffix.firstMatch(bleAdvertName.trim());
    if (m == null) return null;
    final s = m.group(1)!.toLowerCase();
    if (s.length == 5) return s;
    return null;
  }

  /// Slug for mDNS (firmware allows [a-z0-9-], max 23 chars total).
  static String slugify(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.isEmpty) return '';
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    s = s.replaceAll(RegExp(r'-+'), '-');
    s = s.replaceAll(RegExp(r'^-|-$'), '');
    return s;
  }

  /// `{slug}-cst1pot-{mac5}.local` (23 char ESP host limit).
  static String? buildLanDisplayHost({
    required String smokerLabel,
    required String macSuffix5,
  }) {
    final suffix = macSuffix5.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{5}$').hasMatch(suffix)) return null;
    final slug = slugify(smokerLabel);
    if (slug.isEmpty) return null;
    const maxLen = 23;
    final fixed = hostMarker.length + suffix.length + 2; // two hyphens
    var host = '$slug-$hostMarker-$suffix';
    if (host.length > maxLen) {
      final maxSlug = maxLen - fixed;
      if (maxSlug < 1) return null;
      host = '${slug.substring(0, maxSlug)}-$hostMarker-$suffix';
    }
    return LanHost.withLocalSuffix(host);
  }

  static String previewHost(String smokerLabel, String macSuffix5) {
    final built = buildLanDisplayHost(
      smokerLabel: smokerLabel,
      macSuffix5: macSuffix5,
    );
    if (built == null || built.isEmpty) return '';
    return built.replaceAll('-$hostMarker-', '-$hostMarkerDisplay-');
  }
}
