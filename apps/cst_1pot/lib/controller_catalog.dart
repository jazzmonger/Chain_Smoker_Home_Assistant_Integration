import 'controller_lan_display_name.dart';
import 'controller_profile.dart';
import 'controller_registry.dart';
import 'phone_wifi_info.dart';
import 'lan_host.dart';
import 'phone_link_policy.dart';
import 'portal_api.dart';
import 'portal_http_policy.dart';
import 'secure_prefs.dart';
import 'app_setup_store.dart';

/// Merge portal account devices with locally provisioned profiles.
class ControllerCatalogEntry {
  const ControllerCatalogEntry({
    required this.deviceId,
    required this.label,
    required this.localProvisioned,
    this.portalOnline,
    this.profile,
    this.portalOnly = false,
  });

  final String deviceId;
  final String label;
  final bool localProvisioned;
  final bool? portalOnline;
  final ControllerProfile? profile;
  final bool portalOnly;
}

abstract final class ControllerCatalog {
  static DateTime? _lastPortalMyDevicesFetch;
  static List<PortalMyDevice> _cachedPortalRows = const [];

  static void invalidatePortalCache() {
    _lastPortalMyDevicesFetch = null;
    _cachedPortalRows = const [];
  }

  static String _mergeKey(String deviceId) {
    final t = deviceId.trim();
    if (t.isEmpty) return t;
    return LanHost.normalizeDeviceId(t) ??
        LanHost.esphomeDeviceName(t).toLowerCase();
  }

  /// True when two saved controllers share this friendly name.
  /// A copied name must not block the portal alias for that unit.
  static bool _localFriendlyNameCollides(
    ControllerProfile local,
    List<ControllerProfile> profiles,
  ) {
    final name = local.displayName?.trim().toLowerCase() ?? '';
    if (name.isEmpty) return false;
    var count = 0;
    for (final p in profiles) {
      if ((p.displayName?.trim().toLowerCase() ?? '') == name) count++;
    }
    return count > 1;
  }

  /// Per-device label for picker and Settings (not the active-slot global name).
  static String entryLabel({
    required String deviceId,
    ControllerProfile? profile,
    PortalMyDevice? portalRow,
  }) {
    final fromProfile = profile?.displayName?.trim();
    if (fromProfile != null &&
        fromProfile.isNotEmpty &&
        !LanHost.isHardwareIdLabel(fromProfile, deviceId)) {
      return fromProfile;
    }
    final portalAlias = portalRow?.smokerAlias?.trim();
    if (portalAlias != null &&
        portalAlias.isNotEmpty &&
        !LanHost.isHardwareIdLabel(portalAlias, deviceId)) {
      return portalAlias;
    }
    final portal = portalRow?.label.trim();
    if (portal != null &&
        portal.isNotEmpty &&
        !LanHost.isHardwareIdLabel(portal, deviceId)) {
      return portal;
    }
    return profile?.label ?? portalRow?.label ?? 'Controller';
  }

  static Future<bool> _hasPortalSession() async {
    final session = await SecurePrefs.readPortalSession();
    return session != null && session.isNotEmpty;
  }

  static Future<bool> _localProvisionedOnPhone(ControllerProfile? profile) async {
    if (profile == null) return false;
    final verified =
        await AppSetupStore.loadVerifiedLanIpForDevice(profile.deviceId);
    return profile.phoneCanUseLocally(verifiedLanIp: verified);
  }

  /// Background sync when the app resumes. Respects throttle and local path.
  static Future<void> syncPortalIfDue({
    required bool lanCookLive,
    required bool useBleForLocal,
    required bool bleCookLive,
  }) async {
    await loadMerged(
      lanCookLive: lanCookLive,
      useBleForLocal: useBleForLocal,
      bleCookLive: bleCookLive,
    );
  }

  /// [forcePortalFetch] bypasses the 60 s throttle (picker open, BLE setup).
  /// When home Wi-Fi MQTT or BLE carries live grill data, portal REST is skipped
  /// unless [forcePortalFetch] is true.
  static Future<List<ControllerCatalogEntry>> loadMerged({
    PortalApi? api,
    bool forcePortalFetch = false,
    bool lanCookLive = false,
    bool useBleForLocal = true,
    bool bleCookLive = false,
  }) async {
    await ControllerRegistry.instance.ensureLoaded();

    final localStatus = PhoneLinkPolicy.localGrillStatusPathLive(
      lanCookLive: lanCookLive,
      useBleForLocal: useBleForLocal,
      bleCookLive: bleCookLive,
    );
    final mayHitPortal = !localStatus || forcePortalFetch;
    final hasSession = await _hasPortalSession();
    final portalDue = PortalHttpPolicy.due(
      _lastPortalMyDevicesFetch,
      force: forcePortalFetch,
    );

    if (mayHitPortal && hasSession && portalDue) {
      final base = api ?? PortalApi();
      final portalRows = await base.fetchMyDevices();
      _cachedPortalRows = portalRows;
      _lastPortalMyDevicesFetch = DateTime.now();
      final aliasUseCount = <String, int>{};
      for (final row in portalRows) {
        final alias = row.smokerAlias?.trim();
        if (alias == null || alias.isEmpty) continue;
        final key = alias.toLowerCase();
        aliasUseCount[key] = (aliasUseCount[key] ?? 0) + 1;
      }
      await ControllerRegistry.instance.ensureLoaded();
      final profilesForPortal = ControllerRegistry.instance.profiles;
      for (final row in portalRows) {
        final alias = row.smokerAlias?.trim();
        if (alias == null || alias.isEmpty) continue;
        if ((aliasUseCount[alias.toLowerCase()] ?? 0) > 1) continue;
        final key = _mergeKey(row.deviceId);
        ControllerProfile? local;
        for (final p in profilesForPortal) {
          if (_mergeKey(p.deviceId) == key) {
            local = p;
            break;
          }
        }
        if (local != null &&
            await _localProvisionedOnPhone(local) &&
            !_localFriendlyNameCollides(local, profilesForPortal)) {
          continue;
        }
        await ControllerRegistry.instance.updateDisplayName(row.deviceId, alias);
      }
    }

    await ControllerRegistry.instance.ensureLoaded();
    final profileCount = ControllerRegistry.instance.profiles.length;
    final onHomeLan = await PhoneWifiInfo.hasLanWifiIpv4();
    if (onHomeLan && (forcePortalFetch || profileCount > 1)) {
      await ControllerLanDisplayName.refreshFromLanMqtt(
        activeBrokerIp: ControllerRegistry.instance.liveLanBrokerIp,
      );
    }

    await ControllerRegistry.instance.ensureLoaded();
    final profilesAfterPortal = ControllerRegistry.instance.profiles;
    final portalRows = _cachedPortalRows;
    final byId = <String, ControllerProfile>{};
    for (final p in profilesAfterPortal) {
      byId[_mergeKey(p.deviceId)] = p;
    }
    final out = <ControllerCatalogEntry>[];
    final seen = <String>{};

    for (final row in portalRows) {
      if (row.deviceId.isEmpty) continue;
      final key = _mergeKey(row.deviceId);
      if (key.isEmpty) continue;
      final profile = byId[key];
      if (profile == null &&
          ControllerRegistry.instance.isPortalDeviceHiddenOnPhone(row.deviceId)) {
        continue;
      }
      seen.add(key);
      final id = profile?.deviceId ?? row.deviceId;
      final local = await _localProvisionedOnPhone(profile);
      out.add(
        ControllerCatalogEntry(
          deviceId: id,
          label: entryLabel(
            deviceId: id,
            profile: profile,
            portalRow: row,
          ),
          localProvisioned: local,
          portalOnline: row.online,
          profile: profile,
          portalOnly: profile == null || !local,
        ),
      );
    }

    for (final p in profilesAfterPortal) {
      final key = _mergeKey(p.deviceId);
      if (seen.contains(key)) continue;
      out.add(
        ControllerCatalogEntry(
          deviceId: p.deviceId,
          label: entryLabel(deviceId: p.deviceId, profile: p),
          localProvisioned: await _localProvisionedOnPhone(p),
          portalOnline: null,
          profile: p,
        ),
      );
    }

    out.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return out;
  }
}
