import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_setup_store.dart';
import 'controller_command_gate.dart';
import 'controller_lan_display_name.dart';
import 'controller_lan_probe.dart';
import 'controller_profile.dart';
import 'lan_host.dart';
import 'link_trace.dart';
import 'phone_wifi_info.dart';
import 'secure_prefs.dart';
import 'tailnet_host.dart';
import 'tailscale_platform.dart';

/// Multi-controller profiles + active-slot sync with [AppSetupStore].
class ControllerRegistry extends ChangeNotifier {
  ControllerRegistry._();
  static final ControllerRegistry instance = ControllerRegistry._();

  static const _keyProfilesJson = 'cst1pot_controller_profiles_json';
  static const _keyActiveDeviceId = 'cst1pot_active_controller_id';
  static const _migrationDone = 'cst1pot_controller_registry_migrated';
  /// Portal controllers removed from this phone without leaving the account.
  static const _keyHiddenPortal = 'cst1pot_phone_hidden_portal_ids';

  List<ControllerProfile> _profiles = [];
  String? _activeDeviceId;
  final Set<String> _hiddenPortalKeys = {};
  var _loaded = false;

  static const _defaultReachabilityInterval = Duration(seconds: 5);
  Duration _reachabilityInterval = _defaultReachabilityInterval;

  /// LAN MQTT is already up on this broker. The 5 s poll must not open another
  /// TCP connection just to drop it.
  String? _liveLanBrokerIp;

  void noteLanMqttBroker(String? ip) {
    final v = ip?.trim() ?? '';
    if (LanHost.isIpv4(v) && !TailnetHost.isTailnetIpv4(v)) {
      _liveLanBrokerIp = v;
    } else {
      _liveLanBrokerIp = null;
    }
    ControllerLanProbe.noteSession(_liveLanBrokerIp);
  }
  static const _reachabilityFailLimit = 5;
  final Map<String, _LanReachState> _lanReach = {};
  Timer? _reachabilityTimer;
  var _reachabilityBusy = false;

  List<ControllerProfile> get profiles => List.unmodifiable(_profiles);
  String? get activeDeviceId => _activeDeviceId;
  String? get liveLanBrokerIp => _liveLanBrokerIp;

  ControllerProfile? get activeProfile {
    final id = _activeDeviceId;
    if (id == null || id.isEmpty) return null;
    for (final p in _profiles) {
      if (p.deviceId == id) return p;
    }
    return null;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await _loadFromPrefs();
    await _loadHiddenPortalIds();
    await _migrateSingleControllerIfNeeded();
    await _upgradeStaleProvisionFlags();
    await _repairForeignLanHosts();
    await _reconcilePerDeviceDisplayNames();
    _loaded = true;
    notifyListeners();
  }

  /// Profiles saved before LAN re-link stored bleVerified:false while MQTT creds exist.
  Future<void> _reconcilePerDeviceDisplayNames() async {
    var changed = false;
    for (var i = 0; i < _profiles.length; i++) {
      final p = _profiles[i];
      final perDevice =
          (await AppSetupStore.loadSmokerDisplayNameForDevice(p.deviceId))
              ?.trim();
      final profileName = p.displayName?.trim() ?? '';
      if (perDevice != null && perDevice.isNotEmpty) {
        if (profileName != perDevice) {
          _profiles[i] = p.copyWith(displayName: perDevice);
          changed = true;
        }
      } else if (profileName.isNotEmpty) {
        await AppSetupStore.saveSmokerDisplayNameForDevice(
          p.deviceId,
          profileName,
        );
      }
    }
    if (changed) await _saveProfiles();
  }

  Future<void> _upgradeStaleProvisionFlags() async {
    var changed = false;
    for (var i = 0; i < _profiles.length; i++) {
      final p = _profiles[i];
      if (p.bleVerified && !p.needsPairing) continue;
      final verified = await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId);
      if (!p.phoneCanUseLocally(verifiedLanIp: verified)) continue;
      _profiles[i] = p.copyWith(bleVerified: true, needsPairing: false);
      changed = true;
    }
    if (changed) await _saveProfiles();
  }

  /// Live LAN MQTT to this unit — keep catalog and picker in sync with reality.
  Future<void> confirmPhoneProvisioned(String deviceId) async {
    await ensureLoaded();
    final key = _profileMergeKey(deviceId);
    final idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx < 0) return;
    final p = _profiles[idx];
    if (p.bleVerified && !p.needsPairing) return;
    _profiles[idx] = p.copyWith(bleVerified: true, needsPairing: false);
    await _saveProfiles();
    notifyListeners();
  }

  Future<void> _loadFromPrefs() async {
    final p = await AppSetupStore.sharedPreferences();
    _profiles = ControllerProfile.decodeList(p.getString(_keyProfilesJson));
    _activeDeviceId = p.getString(_keyActiveDeviceId)?.trim();
    if (_activeDeviceId != null && _activeDeviceId!.isEmpty) {
      _activeDeviceId = null;
    }
  }

  Future<void> _saveProfiles() async {
    final p = await AppSetupStore.sharedPreferences();
    await p.setString(_keyProfilesJson, ControllerProfile.encodeList(_profiles));
    if (_activeDeviceId != null && _activeDeviceId!.isNotEmpty) {
      await p.setString(_keyActiveDeviceId, _activeDeviceId!);
    } else {
      await p.remove(_keyActiveDeviceId);
    }
  }

  Future<void> _migrateSingleControllerIfNeeded() async {
    final p = await AppSetupStore.sharedPreferences();
    if (p.getBool(_migrationDone) == true && _profiles.isNotEmpty) {
      return;
    }
    if (_profiles.isNotEmpty) {
      await p.setBool(_migrationDone, true);
      return;
    }
    final host = await AppSetupStore.loadTrustedHost();
    if (host == null || host.trim().isEmpty) {
      await p.setBool(_migrationDone, true);
      return;
    }
    final deviceId = LanHost.canonicalUnitHost(
          savedHost: host,
          grillLanHostname: host,
        ) ??
        LanHost.esphomeDeviceName(host);
    if (deviceId.isEmpty || !LanHost.looksLikeUnitHost(deviceId)) {
      await p.setBool(_migrationDone, true);
      return;
    }
    final profile = await _profileFromActiveSlot(
      deviceId,
      host: host,
      allowGlobalName: true,
    );
    _profiles = [profile];
    _activeDeviceId = deviceId;
    await _saveProfiles();
    await p.setBool(_migrationDone, true);
  }

  Future<ControllerProfile> _profileFromActiveSlot(
    String deviceId, {
    String? host,
    String? preserveDisplayName,
    String? preserveManualLanIp,
    bool allowGlobalName = false,
  }) async {
    final h = host ?? (await AppSetupStore.loadHost());
    final perDevice =
        (await AppSetupStore.loadSmokerDisplayNameForDevice(deviceId))?.trim();
    final kept = preserveDisplayName?.trim();
    final globalName = allowGlobalName
        ? (await AppSetupStore.loadSmokerDisplayName())?.trim()
        : null;
    final name = perDevice != null && perDevice.isNotEmpty
        ? perDevice
        : kept != null && kept.isNotEmpty
            ? kept
            : globalName != null && globalName.isNotEmpty
                ? globalName
                : null;
    final keptManual = preserveManualLanIp?.trim();
    final globalManual = allowGlobalName
        ? (await AppSetupStore.loadManualLanIp())?.trim()
        : null;
    final manual = keptManual != null && keptManual.isNotEmpty
        ? keptManual
        : globalManual != null && globalManual.isNotEmpty
            ? globalManual
            : null;
    final tail = await AppSetupStore.loadTailnetHost();
    final net = await AppSetupStore.loadNetworkPrefs();
    final pass = net['mqttPass'] ?? '';
    if (pass.isNotEmpty) {
      await SecurePrefs.writeCloudMqttPass(deviceId, pass);
    }
    final discoveredLanIp = await AppSetupStore.loadLastLanIpForDevice(deviceId);
    final verified = await AppSetupStore.loadVerifiedLanIpForDevice(deviceId);
    final bleVerified = await AppSetupStore.hasBleVerifiedHost() ||
        verified != null ||
        (net['mqttUser']?.trim().isNotEmpty ?? false);
    return ControllerProfile(
      deviceId: deviceId,
      displayName: name,
      lanHost: h,
      bleVerified: bleVerified,
      manualLanIp: manual,
      tailnetHost: tail,
      mqttBroker: net['mqttBroker'],
      mqttPort: int.tryParse(net['mqttPort'] ?? ''),
      mqttUser: net['mqttUser'],
      mqttId: net['mqttId']?.isNotEmpty == true ? net['mqttId'] : deviceId,
      discoveredLanIp: discoveredLanIp,
    );
  }

  /// Copy global prefs into the active profile record.
  Future<void> persistActiveToSlot() async {
    await ensureLoaded();
    final id = _activeDeviceId;
    if (id == null || id.isEmpty) {
      final host = await AppSetupStore.loadTrustedHost();
      if (host == null) return;
      final derived = LanHost.canonicalUnitHost(
        savedHost: host,
        grillLanHostname: host,
      );
      if (derived == null) return;
      _activeDeviceId = derived;
    }
    final deviceId = _activeDeviceId!;
    final key = _profileMergeKey(deviceId);
    // An older switch can finish late and leave another controller's host in
    // the shared settings. Copying that in is how one unit's name reached
    // another unit's hostname.
    if (await _activeSlotPrefsNameOtherUnit(deviceId)) return;
    var idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    final keepName = idx >= 0 ? _profiles[idx].displayName : null;
    final keepManual = idx >= 0 ? _profiles[idx].manualLanIp : null;
    final updated = await _profileFromActiveSlot(
      deviceId,
      preserveDisplayName: keepName,
      preserveManualLanIp: keepManual,
    );
    if (_hostNamesOtherUnit(deviceId, updated.lanHost)) return;
    idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx >= 0) {
      _profiles[idx] = updated.copyWith(deviceId: _profiles[idx].deviceId);
    } else {
      _profiles.add(updated);
    }
    await _saveProfiles();
    notifyListeners();
  }

  static String _profileMergeKey(String deviceId) {
    final t = deviceId.trim();
    if (t.isEmpty) return t;
    return LanHost.normalizeDeviceId(t) ??
        LanHost.esphomeDeviceName(t).toLowerCase();
  }

  /// Split-stack profiles use `cst1pot-{6hex}`.
  ///
  /// A profile that already has that id keeps it. The LAN host only upgrades
  /// an older id for the same unit. A hostname never renames a profile to a
  /// different controller, because that copies one unit's name onto another.
  static String canonicalSplitProfileDeviceId(
    String deviceId, {
    String? lanHost,
  }) {
    final normalized = LanHost.normalizeDeviceId(deviceId);
    if (normalized != null && LanHost.isSplitUnitHost(normalized)) {
      return normalized;
    }
    final bare = LanHost.esphomeDeviceName(deviceId);
    if (LanHost.isSplitUnitHost(bare)) return bare;
    final host = lanHost?.trim() ?? '';
    if (host.isNotEmpty &&
        LanHost.isSplitUnitHost(host) &&
        !_hostNamesOtherUnit(deviceId, host)) {
      return LanHost.esphomeDeviceName(host);
    }
    return deviceId.trim();
  }

  /// True when [host] is a controller hostname for a different unit than
  /// [deviceId].
  static bool _hostNamesOtherUnit(String deviceId, String? host) {
    final h = host?.trim() ?? '';
    final id = deviceId.trim();
    if (h.isEmpty || id.isEmpty || LanHost.isIpv4(h)) return false;
    if (!LanHost.looksLikeUnitHost(h) || !LanHost.looksLikeUnitHost(id)) {
      return false;
    }
    return !LanHost.deviceIdsMatch(id, h);
  }

  /// The shared phone settings (host, cloud login) are one set for the
  /// selected controller. When they name another unit they must not be
  /// copied into this profile.
  Future<bool> _activeSlotPrefsNameOtherUnit(String deviceId) async {
    if (_hostNamesOtherUnit(deviceId, await AppSetupStore.loadHost())) {
      return true;
    }
    final net = await AppSetupStore.loadNetworkPrefs();
    return _hostNamesOtherUnit(deviceId, net['mqttId']);
  }

  /// This unit's own hostname, or none when it cannot be derived.
  static String? _ownLanHost(String deviceId) {
    final id = LanHost.esphomeDeviceName(deviceId);
    return LanHost.isSplitUnitHost(id) ? LanHost.withLocalSuffix(id) : null;
  }

  /// Drop a hostname that belongs to another controller.
  static ControllerProfile _withOwnLanHost(ControllerProfile p) {
    if (!_hostNamesOtherUnit(p.deviceId, p.lanHost)) return p;
    final own = _ownLanHost(p.deviceId);
    return own == null
        ? p.copyWith(clearLanHost: true)
        : p.copyWith(lanHost: own);
  }

  Future<void> _repairForeignLanHosts() async {
    var changed = false;
    for (var i = 0; i < _profiles.length; i++) {
      final fixed = _withOwnLanHost(_profiles[i]);
      if (identical(fixed, _profiles[i])) continue;
      _profiles[i] = fixed;
      changed = true;
    }
    if (changed) await _saveProfiles();
  }

  /// Load profile into global prefs (active slot).
  Future<void> loadActiveFromSlot(String deviceId) async {
    await ensureLoaded();
    final id =
        LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim().toLowerCase();
    if (id.isEmpty) return;
    ControllerProfile? profile;
    for (final p in _profiles) {
      if (p.deviceId == id ||
          _profileMergeKey(p.deviceId) == _profileMergeKey(id)) {
        profile = p;
        break;
      }
    }
    profile ??= ControllerProfile(deviceId: id, needsPairing: true);

    final ownHost = _withOwnLanHost(profile);
    if (!identical(ownHost, profile)) {
      profile = ownHost;
      await upsertProfile(profile);
    }

    final canonical = canonicalSplitProfileDeviceId(
      profile.deviceId,
      lanHost: profile.lanHost,
    );
    if (canonical != profile.deviceId) {
      profile = profile.copyWith(deviceId: canonical);
      await upsertProfile(profile);
    }

    _activeDeviceId = profile.deviceId;
    final slotId = profile.deviceId;
    await _saveProfiles();

    final slotName = profile.displayName?.trim() ??
        (await AppSetupStore.loadSmokerDisplayNameForDevice(slotId))?.trim();
    if (slotName != null && slotName.isNotEmpty) {
      await AppSetupStore.saveSmokerDisplayName(slotName);
      await AppSetupStore.saveSmokerDisplayNameForDevice(slotId, slotName);
    } else {
      await AppSetupStore.clearSmokerDisplayName();
    }

    if (profile.lanHost != null && profile.bleVerified) {
      await AppSetupStore.saveHostFromBle(profile.lanHost!);
    } else if (profile.lanHost != null) {
      await AppSetupStore.saveHost(profile.lanHost!);
    } else {
      await AppSetupStore.clearLanHostForSwitch();
    }

    if (profile.manualLanIp != null) {
      await AppSetupStore.saveManualLanIp(profile.manualLanIp!);
    } else {
      await AppSetupStore.clearManualLanIp();
    }

    if (profile.tailnetHost != null) {
      await AppSetupStore.saveTailnetHost(profile.tailnetHost!);
    } else {
      await AppSetupStore.clearTailnetHost();
    }

    final cloudPass =
        await SecurePrefs.readCloudMqttPass(id) ?? '';
    await AppSetupStore.saveNetworkPrefs(
      mqttBroker: profile.mqttBroker,
      mqttPort: profile.mqttPort,
      mqttUser: profile.mqttUser,
      mqttPass: cloudPass.isNotEmpty ? cloudPass : null,
      mqttId: profile.mqttId ?? slotId,
      deviceId: slotId,
    );

    final remembered = profile.discoveredLanIp?.trim() ?? '';
    final stored = await AppSetupStore.loadLastLanIpForDevice(slotId);
    final keep = remembered.isNotEmpty && LanHost.isIpv4(remembered)
        ? remembered
        : (stored != null && LanHost.isIpv4(stored) ? stored : '');
    if (keep.isNotEmpty) {
      await AppSetupStore.saveLastLanIp(keep, deviceId: slotId);
      if (profile.discoveredLanIp != keep) {
        final idx = _profiles.indexWhere(
          (p) => _profileMergeKey(p.deviceId) == _profileMergeKey(slotId),
        );
        if (idx >= 0) {
          _profiles[idx] = _profiles[idx].copyWith(discoveredLanIp: keep);
          profile = _profiles[idx];
          await _saveProfiles();
        }
      }
    } else {
      await AppSetupStore.clearLastLanIp();
      await AppSetupStore.clearLastLanIpForDevice(slotId);
    }

    final temps = await AppSetupStore.loadTempsGraphSourceForDevice(slotId);
    if (temps != null && temps.isNotEmpty) {
      await AppSetupStore.saveTempsGraphSource(temps);
    }

    notifyListeners();
  }

  /// Drop saved phone/portal profiles that are not in the HA grill list.
  Future<void> retainHaProfiles(Iterable<String> deviceIds) async {
    await ensureLoaded();
    final keep = <String>{
      for (final id in deviceIds)
        if (id.trim().isNotEmpty) _profileMergeKey(id),
    };
    final before = _profiles.length;
    _profiles.removeWhere((p) => !keep.contains(_profileMergeKey(p.deviceId)));
    final active = _activeDeviceId;
    if (active != null &&
        active.isNotEmpty &&
        !keep.contains(_profileMergeKey(active))) {
      _activeDeviceId = _profiles.isEmpty ? null : _profiles.first.deviceId;
    }
    if (_profiles.length != before || _activeDeviceId != active) {
      await _saveProfiles();
      notifyListeners();
    }
  }

  Future<void> upsertProfile(ControllerProfile profile) async {
    await ensureLoaded();
    await _forgetPhoneHide(profile.deviceId);
    final key = _profileMergeKey(profile.deviceId);
    final idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx >= 0) {
      _profiles[idx] = profile.copyWith(deviceId: _profiles[idx].deviceId);
    } else {
      _profiles.add(profile);
    }
    await _saveProfiles();
    notifyListeners();
  }

  /// Keep phone cache and multi-controller profile in sync with the controller label.
  ///
  /// Notifies only when the stored name changes. The controller picker refreshes
  /// the portal catalog on every notification, and that refresh calls this
  /// method. Notifying when the name is already current restarts the fetch
  /// forever and takes down the VPS portal.
  Future<void> updateDisplayName(String deviceId, String name) async {
    await ensureLoaded();
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final key = _profileMergeKey(id);
    final trimmed = name.trim();
    var changed = false;
    if (trimmed.isNotEmpty && !LanHost.isHardwareIdLabel(trimmed, id)) {
      final prev =
          (await AppSetupStore.loadSmokerDisplayNameForDevice(id))?.trim() ?? '';
      if (prev != trimmed) {
        await AppSetupStore.saveSmokerDisplayNameForDevice(id, trimmed);
        changed = true;
      }
    } else if (trimmed.isEmpty) {
      await AppSetupStore.clearSmokerDisplayNameForDevice(id);
    }
    // Look the row up after the awaits above. The list can change under them.
    final idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx >= 0) {
      final current = (_profiles[idx].displayName ?? '').trim();
      if (current != trimmed) {
        _profiles[idx] = _profiles[idx].copyWith(
          displayName: trimmed.isEmpty ? null : trimmed,
          clearDisplayName: trimmed.isEmpty,
        );
        await _saveProfiles();
        changed = true;
      }
    }
    if (_activeDeviceId != null &&
        _profileMergeKey(_activeDeviceId!) == key) {
      final stored = (await AppSetupStore.loadSmokerDisplayName())?.trim() ?? '';
      if (stored != trimmed) {
        if (trimmed.isEmpty) {
          await AppSetupStore.clearSmokerDisplayName();
        } else {
          await AppSetupStore.saveSmokerDisplayName(trimmed);
        }
        changed = true;
      }
    }
    if (changed) {
      LinkTrace.instance.path('name saved $id "$trimmed"');
      notifyListeners();
    }
  }

  Future<void> setActive(String deviceId) async {
    await ensureLoaded();
    final id =
        LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim().toLowerCase();
    if (id.isEmpty) return;
    _activeDeviceId = id;
    await _saveProfiles();
    notifyListeners();
  }

  /// Removes every local profile for this controller. Does not touch portal membership.
  ///
  /// Split ids (`cst1pot-ce9970`) and older portal ids (`chainsmoker1pot-e9970`)
  /// are the same unit. A merge-key compare leaves the other copy on the phone.
  Future<bool> removeControllerFromPhone(String deviceId) async {
    await ensureLoaded();
    final raw = deviceId.trim();
    if (raw.isEmpty) return false;
    final key = _profileMergeKey(raw);
    final removedIds = <String>[];
    _profiles.removeWhere((p) {
      if (!_sameController(p, raw, key)) return false;
      removedIds.add(p.deviceId);
      if (p.lanHost != null && p.lanHost!.trim().isNotEmpty) {
        removedIds.add(p.lanHost!.trim());
      }
      return true;
    });
    if (removedIds.isEmpty) return false;
    final seen = <String>{};
    for (final id in removedIds) {
      if (!seen.add(id)) continue;
      await AppSetupStore.clearPerDeviceControllerPrefs(id);
    }
    await AppSetupStore.clearPerDeviceControllerPrefs(raw);
    if (key.isNotEmpty) {
      _lanReach.remove(key);
      await AppSetupStore.clearPerDeviceControllerPrefs(key);
    }
    final activeKey = _activeDeviceId == null
        ? ''
        : _profileMergeKey(_activeDeviceId!);
    final activeWasRemoved = _activeDeviceId != null &&
        (activeKey == key ||
            LanHost.deviceIdsMatch(_activeDeviceId, raw));
    if (activeWasRemoved) {
      _activeDeviceId = await pickNextActiveAfterRemoval(raw);
    }
    await _saveProfiles();
    notifyListeners();
    return true;
  }

  /// Drop a portal controller from My controllers on this phone.
  ///
  /// The online account still has it. Pairing that controller again shows the row.
  Future<void> hidePortalDeviceOnPhone(String deviceId) async {
    await ensureLoaded();
    final key = _profileMergeKey(deviceId);
    if (key.isEmpty) return;
    if (!_hiddenPortalKeys.add(key)) return;
    await _saveHiddenPortalIds();
  }

  /// True when this phone's list should skip a portal row that is not saved locally.
  bool isPortalDeviceHiddenOnPhone(String deviceId) {
    if (!_loaded) return false;
    final key = _profileMergeKey(deviceId);
    if (key.isNotEmpty && _hiddenPortalKeys.contains(key)) return true;
    for (final hidden in _hiddenPortalKeys) {
      if (LanHost.deviceIdsMatch(hidden, deviceId)) return true;
      if (key.isNotEmpty && LanHost.deviceIdsMatch(hidden, key)) return true;
    }
    return false;
  }

  Future<void> _loadHiddenPortalIds() async {
    final p = await AppSetupStore.sharedPreferences();
    _hiddenPortalKeys
      ..clear()
      ..addAll(p.getStringList(_keyHiddenPortal) ?? const <String>[]);
  }

  Future<void> _saveHiddenPortalIds() async {
    final p = await AppSetupStore.sharedPreferences();
    final ids = _hiddenPortalKeys.toList()..sort();
    await p.setStringList(_keyHiddenPortal, ids);
  }

  Future<void> _forgetPhoneHide(String deviceId) async {
    final before = _hiddenPortalKeys.length;
    final key = _profileMergeKey(deviceId);
    _hiddenPortalKeys.removeWhere(
      (hidden) =>
          hidden == key || LanHost.deviceIdsMatch(hidden, deviceId),
    );
    if (_hiddenPortalKeys.length != before) {
      await _saveHiddenPortalIds();
    }
  }

  bool _sameController(ControllerProfile profile, String raw, String key) {
    if (key.isNotEmpty && _profileMergeKey(profile.deviceId) == key) {
      return true;
    }
    if (LanHost.deviceIdsMatch(profile.deviceId, raw)) return true;
    final host = profile.lanHost?.trim() ?? '';
    return host.isNotEmpty && LanHost.deviceIdsMatch(host, raw);
  }

  /// Clears the in-memory registry so tests can load a fresh prefs snapshot.
  @visibleForTesting
  void resetForTest() {
    _profiles = [];
    _activeDeviceId = null;
    _hiddenPortalKeys.clear();
    _loaded = false;
    _lanReach.clear();
  }

  Future<void> removeProfile(String deviceId) async {
    await removeControllerFromPhone(deviceId);
  }

  /// Device ids this phone joined by QR. Those stay off Apple and Google backup.
  List<String> localNotifyOnlyDeviceIds() {
    return [
      for (final p in _profiles)
        if (p.localNotifyOnly) p.deviceId,
    ];
  }

  /// Save a controller another phone already set up. Does not send Wi-Fi.
  Future<bool> saveSharedJoin({
    required String deviceId,
    String? displayName,
  }) async {
    await ensureLoaded();
    final id = canonicalSplitProfileDeviceId(deviceId.trim());
    if (!LanHost.isMacUnitHost(id)) return false;
    final host = LanHost.withLocalSuffix(id);
    ControllerProfile? existing;
    for (final p in _profiles) {
      if (_profileMergeKey(p.deviceId) == _profileMergeKey(id)) {
        existing = p;
        break;
      }
    }
    final typedName = displayName?.trim() ?? '';
    final profile = ControllerProfile(
      deviceId: id,
      displayName: typedName.isNotEmpty ? typedName : existing?.displayName,
      lanHost: host,
      bleVerified: true,
      mqttBroker: existing?.mqttBroker,
      mqttPort: existing?.mqttPort,
      mqttUser: existing?.mqttUser,
      tailnetHost: existing?.tailnetHost,
      mqttId: canonicalSplitProfileDeviceId(existing?.mqttId ?? id, lanHost: host),
      discoveredLanIp: existing?.discoveredLanIp,
      manualLanIp: existing?.manualLanIp,
      needsPairing: false,
      localNotifyOnly: true,
    );
    await upsertProfile(profile);
    await setActive(id);
    await loadActiveFromSlot(id);
    await AppSetupStore.markJoinedHost(host);
    return true;
  }

  /// After BLE provision completes for a unit.
  Future<void> completeControllerProvision({
    required String deviceId,
    required String host,
    String? displayName,
    String? lanIp,
    String? mqttBroker,
    int? mqttPort,
    String? mqttUser,
    String? mqttPass,
    String? mqttId,
  }) async {
    await ensureLoaded();
    final id = canonicalSplitProfileDeviceId(deviceId.trim(), lanHost: host);
    ControllerProfile? existing;
    for (final p in _profiles) {
      if (_profileMergeKey(p.deviceId) == _profileMergeKey(id)) {
        existing = p;
        break;
      }
    }
    final ip = lanIp?.trim() ?? '';
    final typedName = displayName?.trim() ?? '';
    final profile = ControllerProfile(
      deviceId: id,
      // A re-link with no new name keeps the name this unit already has.
      displayName: typedName.isNotEmpty ? typedName : existing?.displayName,
      lanHost: host,
      bleVerified: true,
      mqttBroker: mqttBroker ?? existing?.mqttBroker,
      mqttPort: mqttPort ?? existing?.mqttPort,
      mqttUser: mqttUser ?? existing?.mqttUser,
      tailnetHost: existing?.tailnetHost,
      mqttId: canonicalSplitProfileDeviceId(mqttId ?? id, lanHost: host),
      discoveredLanIp: ip.isNotEmpty && LanHost.isIpv4(ip)
          ? ip
          : existing?.discoveredLanIp,
      manualLanIp: existing?.manualLanIp,
      needsPairing: false,
      localNotifyOnly: existing?.localNotifyOnly ?? false,
    );
    await upsertProfile(profile);
    if (mqttPass != null && mqttPass.isNotEmpty) {
      await SecurePrefs.writeCloudMqttPass(id, mqttPass);
    }
    await setActive(id);
    await loadActiveFromSlot(id);
    await AppSetupStore.markSetupDone(
      host: host,
      mqttBroker: mqttBroker,
      mqttPort: mqttPort,
      mqttUser: mqttUser,
      mqttPass: mqttPass,
      mqttId: mqttId ?? id,
    );
  }

  Future<String?> pickNextActiveAfterRemoval(String removedId) async {
    await ensureLoaded();
    final removedKey = _profileMergeKey(removedId);
    for (final p in _profiles) {
      if (_profileMergeKey(p.deviceId) == removedKey) continue;
      if (p.bleVerified) return p.deviceId;
    }
    for (final p in _profiles) {
      if (_profileMergeKey(p.deviceId) == removedKey) continue;
      return p.deviceId;
    }
    return null;
  }

  Future<void>? _warmLanIpsJob;

  /// Resolve and cache LAN IPv4 for every paired controller (startup / resume).
  Future<void> warmAllControllerLanIps() {
    final inflight = _warmLanIpsJob;
    if (inflight != null) return inflight;
    final job = _warmAllControllerLanIpsImpl();
    _warmLanIpsJob = job;
    return job.whenComplete(() {
      if (identical(_warmLanIpsJob, job)) _warmLanIpsJob = null;
    });
  }

  Future<void> _warmAllControllerLanIpsImpl() async {
    await ensureLoaded();
    if (!await PhoneWifiInfo.hasLanWifiIpv4()) return;
    var changed = false;
    for (var i = 0; i < _profiles.length; i++) {
      final p = _profiles[i];
      if (!p.phoneCanUseLocally()) continue;
      final ip = await _resolveLanIpForProfile(p);
      if (ip == null) continue;
      final verified = await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId);
      if (verified == ip) {
        await AppSetupStore.saveLastLanIp(ip, deviceId: p.deviceId);
      }
      if (p.discoveredLanIp != ip) {
        _profiles[i] = p.copyWith(discoveredLanIp: ip);
        changed = true;
      }
    }
    if (changed) await _saveProfiles();
  }

  /// Resolve one controller's LAN IPv4 before switching (uses cache when valid).
  Future<void> refreshLanIpForDevice(String deviceId) async {
    await ensureLoaded();
    if (!await PhoneWifiInfo.hasLanWifiIpv4()) return;
    final key = _profileMergeKey(deviceId);
    final idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx < 0) return;
    final p = _profiles[idx];
    final ip = await _resolveLanIpForProfile(p);
    if (ip == null) return;
    final verified = await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId);
    if (verified == ip) {
      await AppSetupStore.saveLastLanIp(ip, deviceId: p.deviceId);
    }
    if (p.discoveredLanIp != ip) {
      _profiles[idx] = p.copyWith(discoveredLanIp: ip);
      await _saveProfiles();
      notifyListeners();
    }
  }

  /// Find-and-relink on setup: caches, mDNS, then MQTT verify when possible.
  Future<String?> resolveLanIpv4ForRelink(
    String deviceId, {
    bool fastSwitch = false,
  }) async {
    await ensureLoaded();
    final id =
        LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim().toLowerCase();
    if (id.isEmpty) return null;
    await TailscalePlatform.primeLocalNetwork();

    ControllerProfile p;
    final key = _profileMergeKey(id);
    final idx = _profiles.indexWhere(
      (prof) => _profileMergeKey(prof.deviceId) == key,
    );
    if (idx >= 0) {
      p = _profiles[idx];
    } else {
      p = ControllerProfile(
        deviceId: id,
        lanHost: LanHost.withLocalSuffix(id),
      );
    }

    final split = _profileSplitUnit(p);

    Future<String?> ifReachable(String? raw) async {
      final t = raw?.trim() ?? '';
      if (!LanHost.isIpv4(t) || TailnetHost.isTailnetIpv4(t)) return null;
      if (await _controllerLanReachable(t, splitUnit: split)) return t;
      return null;
    }

    String? storedLanIpv4(String? raw) {
      final t = raw?.trim() ?? '';
      if (!LanHost.isIpv4(t) || TailnetHost.isTailnetIpv4(t)) return null;
      return t;
    }

    Future<String?> firstStoredIpv4() async {
      for (final raw in [
        p.manualLanIp,
        p.discoveredLanIp,
        await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId),
        await AppSetupStore.loadLastLanIpForDevice(p.deviceId),
      ]) {
        final t = storedLanIpv4(raw);
        if (t != null) return t;
      }
      return null;
    }

    if (fastSwitch && await PhoneWifiInfo.hasLanWifiIpv4()) {
      final stored = await firstStoredIpv4();
      if (stored != null) {
        final probe = await ControllerLanDisplayName.probeLiveAtBroker(
          deviceId: p.deviceId,
          profileLanHost: p.lanHost,
          brokerIp: stored,
        );
        final liveId = probe?.deviceId?.trim() ?? '';
        if (liveId.isNotEmpty &&
            ControllerCommandGate.matches(p.deviceId, liveId)) {
          return stored;
        }
        if (liveId.isNotEmpty) {
          await AppSetupStore.clearVerifiedLanIpForDevice(p.deviceId);
          await AppSetupStore.clearLastLanIpForDevice(p.deviceId);
        }
      }
    }

    for (final cand in [
      await ifReachable(p.manualLanIp),
      await ifReachable(p.discoveredLanIp),
      await ifReachable(await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId)),
      await ifReachable(await AppSetupStore.loadLastLanIpForDevice(p.deviceId)),
    ]) {
      if (cand != null) return cand;
    }

    // iOS Local Network: a pre-connect TCP probe can fail before permission
    // is granted; still dial the saved broker IPv4 so MQTT can open the socket.
    if (await PhoneWifiInfo.hasLanWifiIpv4()) {
      final stored = await firstStoredIpv4();
      if (stored != null) return stored;
    }

    final host = _profileConnectHost(p);
    if (host.isEmpty) return null;
    if (LanHost.isIpv4(host)) {
      if (await _controllerLanReachable(host, splitUnit: split)) {
        await noteDiscoveredLanIp(p.deviceId, host);
      }
      return host;
    }
    final fqdn = host.toLowerCase().endsWith('.local')
        ? host
        : LanHost.withLocalSuffix(LanHost.stripLocalSuffix(host));
    final resolved = await TailscalePlatform.resolveLanIpv4(fqdn);
    if (resolved == null || !LanHost.isIpv4(resolved)) return null;
    if (await _controllerLanReachable(resolved, splitUnit: split)) {
      await noteDiscoveredLanIp(p.deviceId, resolved);
    }
    return resolved;
  }

  bool _profileSplitUnit(ControllerProfile p) =>
      ControllerLanProbe.profileIsSplitUnit(
        deviceId: p.deviceId,
        lanHost: p.lanHost,
      );

  /// User typed this controller's address. Does not copy it onto other units.
  Future<void> setManualLanIp(String deviceId, String? ip) async {
    await ensureLoaded();
    final key = _profileMergeKey(deviceId);
    final idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx < 0) return;
    final v = ip?.trim() ?? '';
    if (v.isEmpty) {
      _profiles[idx] = _profiles[idx].copyWith(clearManualLanIp: true);
    } else if (LanHost.isIpv4(v)) {
      _profiles[idx] = _profiles[idx].copyWith(manualLanIp: v);
      await AppSetupStore.saveManualLanIp(v);
      await AppSetupStore.saveLastLanIp(v, deviceId: _profiles[idx].deviceId);
      await AppSetupStore.clearVerifiedLanIpForDevice(_profiles[idx].deviceId);
    } else {
      return;
    }
    await _saveProfiles();
    notifyListeners();
  }

  /// Remember broker IPv4 for one controller (live session or mDNS warm).
  Future<void> noteDiscoveredLanIp(String deviceId, String ip) async {
    final v = ip.trim();
    if (!LanHost.isIpv4(v) || TailnetHost.isTailnetIpv4(v)) return;
    await ensureLoaded();
    await AppSetupStore.saveLastLanIp(v, deviceId: deviceId);
    final key = _profileMergeKey(deviceId);
    final idx = _profiles.indexWhere(
      (p) => _profileMergeKey(p.deviceId) == key,
    );
    if (idx < 0) return;
    if (_profiles[idx].discoveredLanIp == v) return;
    _profiles[idx] = _profiles[idx].copyWith(discoveredLanIp: v);
    await _saveProfiles();
    notifyListeners();
  }

  static Future<bool> _controllerLanReachable(
    String ip, {
    required bool splitUnit,
  }) =>
      ControllerLanProbe.tcpReachable(ip, splitUnit: splitUnit);

  Future<String?> _resolveLanIpForProfile(ControllerProfile p) async {
    final split = _profileSplitUnit(p);
    final manual = p.manualLanIp?.trim() ?? '';
    if (LanHost.isIpv4(manual) &&
        await _controllerLanReachable(manual, splitUnit: split)) {
      return manual;
    }
    final cached = p.discoveredLanIp?.trim() ?? '';
    if (LanHost.isIpv4(cached) &&
        await _controllerLanReachable(cached, splitUnit: split)) {
      return cached;
    }
    final stored = await AppSetupStore.loadLastLanIpForDevice(p.deviceId);
    if (stored != null &&
        LanHost.isIpv4(stored) &&
        await _controllerLanReachable(stored, splitUnit: split)) {
      return stored.trim();
    }
    final host = _profileConnectHost(p);
    if (host.isEmpty) return null;
    if (LanHost.isIpv4(host)) {
      return await _controllerLanReachable(host, splitUnit: split)
          ? host
          : null;
    }
    final resolved = await TailscalePlatform.resolveLanIpv4(host);
    if (resolved == null || !LanHost.isIpv4(resolved)) return null;
    if (!await _controllerLanReachable(resolved, splitUnit: split)) {
      return null;
    }
    return resolved;
  }

  static String _profileConnectHost(ControllerProfile p) {
    final saved = p.lanHost?.trim() ?? '';
    if (saved.isNotEmpty) {
      return LanHost.normalizeDisplay(saved) ?? saved;
    }
    final id = LanHost.normalizeDeviceId(p.deviceId) ?? p.deviceId.trim();
    if (LanHost.isMacUnitHost(id)) {
      return LanHost.withLocalSuffix(id);
    }
    return id;
  }

  /// Home LAN cook port probe for picker (null until probed on home Wi-Fi).
  bool? lanReachableOnline(String deviceId) {
    final key = _profileMergeKey(deviceId);
    return _lanReach[key]?.online;
  }

  void markLanReachableOnline(String deviceId, {required bool online}) {
    final key = _profileMergeKey(deviceId);
    if (key.isEmpty) return;
    final st = _lanReach.putIfAbsent(key, _LanReachState.new);
    final nextFail = online ? 0 : _reachabilityFailLimit;
    if (st.online == online && st.failStreak == nextFail) return;
    st.online = online;
    st.failStreak = nextFail;
    notifyListeners();
  }

  void startLanReachabilityPolling({Duration? interval}) {
    final next = interval ?? _defaultReachabilityInterval;
    if (_reachabilityInterval != next) {
      _reachabilityInterval = next;
      stopLanReachabilityPolling();
    }
    if (_reachabilityTimer != null) return;
    _reachabilityTimer = Timer.periodic(_reachabilityInterval, (_) {
      unawaited(_runReachabilityProbe());
    });
    unawaited(_runReachabilityProbe());
  }

  void stopLanReachabilityPolling() {
    _reachabilityTimer?.cancel();
    _reachabilityTimer = null;
  }

  Future<void> _runReachabilityProbe() async {
    if (_reachabilityBusy) return;
    _reachabilityBusy = true;
    try {
      await ensureLoaded();
      if (!await PhoneWifiInfo.hasLanWifiIpv4()) {
        if (_lanReach.isNotEmpty) {
          _lanReach.clear();
          notifyListeners();
        }
        return;
      }
      var changed = false;
      for (final p in _profiles) {
        if (!p.phoneCanUseLocally()) continue;
        final key = _profileMergeKey(p.deviceId);
        if (key.isEmpty) continue;
        final st = _lanReach.putIfAbsent(key, _LanReachState.new);
        final ip = await _probeIpForReachability(p);
        final split = _profileSplitUnit(p);
        final sessionUp = ip != null && ip == _liveLanBrokerIp;
        final ok = sessionUp ||
            (ip != null &&
                LanHost.isIpv4(ip) &&
                await _controllerLanReachable(ip, splitUnit: split));
        if (ok) {
          if (st.online != true) changed = true;
          st.failStreak = 0;
          st.online = true;
        } else {
          st.failStreak++;
          final wasOnline = st.online == true;
          if (st.failStreak >= _reachabilityFailLimit &&
              (wasOnline || st.online == null)) {
            if (st.online != false) changed = true;
            st.online = false;
          }
        }
      }
      if (changed) notifyListeners();
    } finally {
      _reachabilityBusy = false;
    }
  }

  Future<String?> _probeIpForReachability(ControllerProfile p) async {
    final verified = await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId);
    if (verified != null && LanHost.isIpv4(verified)) return verified;
    final cached = p.discoveredLanIp?.trim() ?? '';
    if (LanHost.isIpv4(cached)) return cached;
    final stored = await AppSetupStore.loadLastLanIpForDevice(p.deviceId);
    if (stored != null && LanHost.isIpv4(stored)) return stored;
    final host = _profileConnectHost(p);
    if (host.isEmpty) return null;
    if (LanHost.isIpv4(host)) return host;
    return TailscalePlatform.resolveLanIpv4(host);
  }
}

class _LanReachState {
  int failStreak = 0;
  bool? online;
}
