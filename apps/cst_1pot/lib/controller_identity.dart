import 'controller_profile.dart';
import 'lan_host.dart';

/// Unmistakable ids when two controllers share the same friendly name.
abstract final class ControllerIdentity {
  /// mDNS hostname from the C5 radio (`cst1pot-abcdef.local`), not truncated.
  static String fullC5LanHostname({
    required String deviceId,
    String? profileLanHost,
    String? liveLanHostname,
  }) {
    for (final raw in [liveLanHostname, profileLanHost]) {
      final t = raw?.trim() ?? '';
      if (t.isEmpty) continue;
      final display = LanHost.normalizeDisplay(t);
      if (display != null && !LanHost.isIpv4(display)) {
        return display;
      }
    }
    final base = LanHost.stripLocalSuffix(deviceId.trim());
    if (base.isEmpty) return '--';
    if (LanHost.isSplitUnitHost(base) || base.toLowerCase().startsWith('cst1pot-')) {
      return LanHost.withLocalSuffix(base);
    }
    final canon = LanHost.normalizeDeviceId(deviceId) ?? base;
    return LanHost.withLocalSuffix(LanHost.stripLocalSuffix(canon));
  }

  /// Short radio id (`cst1pot-ce9970`) for subtitles and logs.
  static String radioDeviceId({
    required String registryDeviceId,
    String? liveMqttDeviceId,
    String? profileLanHost,
  }) {
    final live = liveMqttDeviceId?.trim() ?? '';
    if (live.isNotEmpty) {
      return LanHost.stripLocalSuffix(live);
    }
    final host = profileLanHost?.trim() ?? '';
    if (host.isNotEmpty) {
      return LanHost.stripLocalSuffix(host);
    }
    final norm = LanHost.normalizeDeviceId(registryDeviceId) ??
        LanHost.stripLocalSuffix(registryDeviceId);
    return norm;
  }

  static String phoneRegistryDeviceId(String? deviceId) {
    final t = deviceId?.trim() ?? '';
    if (t.isEmpty) return '--';
    return LanHost.stripLocalSuffix(
      LanHost.normalizeDeviceId(t) ?? t,
    );
  }

  static bool friendlyLabelsAmbiguous(Iterable<String> labels) {
    final seen = <String>{};
    for (final raw in labels) {
      final k = raw.trim().toLowerCase();
      if (k.isEmpty || k == 'controller') continue;
      if (seen.contains(k)) return true;
      seen.add(k);
    }
    return false;
  }

  static String profileLanHostOrDash(ControllerProfile? profile) {
    final h = profile?.lanHost?.trim() ?? '';
    if (h.isEmpty) return '--';
    return LanHost.normalizeDisplay(h) ?? h;
  }
}