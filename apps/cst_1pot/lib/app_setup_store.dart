import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'all_temps_palette.dart';
import 'temps_series_look.dart';
import 'lan_host.dart';
import 'onboarding_step.dart';
import 'phone_link_policy.dart';
import 'portal_api.dart';
import 'secure_prefs.dart';
import 'tailscale_remote_provision.dart';

/// Phone-side setup state (BLE provision + LAN host).
class AppSetupStore {
  static const _keySetupDone = 'cst1pot_setup_done';
  static const _keyDemoWithoutGrill = 'cst1pot_demo_without_grill';
  /// Set when phone pairing was cleared (factory reset / reconfigure). Boot must
  /// open BLE setup, not demo, until [markSetupDone] clears this.
  static const _keyMandatoryBleSetup = 'cst1pot_mandatory_ble_setup';
  /// User completed onboarding permissions primer (BT + iOS Local Network browse).
  static const _keyOnboardingPermissionsPrimer = 'cst1pot_onboarding_permissions_primer';
  static const _keyOnboardingStep = 'cst1pot_onboarding_step';
  static const _keyHost = 'cst1pot_host';
  static const _keyHostBleVerified = 'cst1pot_host_ble_verified';
  static const _keySmokerDisplayName = 'cst1pot_smoker_display_name';
  static const _keyMqttBroker = 'cst1pot_mqtt_broker';
  static const _keyMqttPort = 'cst1pot_mqtt_port';
  static const _keyMqttUser = 'cst1pot_mqtt_user';
  static const _keyMqttPass = 'cst1pot_mqtt_pass';
  static const _keyMqttId = 'cst1pot_mqtt_id';
  static const _keyLastWifiSsid = 'cst1pot_last_wifi_ssid';
  static const _keyLastWifiPass = 'cst1pot_last_wifi_pass';
  static const _keyWifiBySsid = 'cst1pot_wifi_by_ssid';
  static const _keyLastLanIp = 'cst1pot_last_lan_ip';
  static const _keyManualLanIp = 'cst1pot_manual_lan_ip';
  static const _keyWifiEverConnected = 'cst1pot_wifi_ever_connected';
  static const _keyNotifyCellPhone = 'cst1pot_notify_cell_phone';
  static const _keyPortalEmail = 'cst1pot_portal_email';
  static const _keyPortalUrl = 'cst1pot_portal_url';
  static const _keyHaBaseUrl = 'cst1pot_ha_base_url';
  static const _legacyKeyHaIp = 'cst1pot_ha_ip';
  static const _keyTailnetHost = 'cst1pot_tailnet_host';
  static const _keyPhoneTailscaleAuthKey = 'cst1pot_phone_tailscale_auth_key';
  static const _keyTailscaleSetupStep = 'cst1pot_tailscale_setup_step';
  static const _keyPhoneTunnelJoined = 'cst1pot_phone_tunnel_joined';
  static const _keyPhoneNodeHost = 'cst1pot_phone_node_host';
  static const _keyLocalMqttUserPrefix = 'cst1pot_local_mqtt_user:';
  static const _keyLocalMqttPassPrefix = 'cst1pot_local_mqtt_pass:';
  static const _keyUseBleForLocal = 'cst1pot_use_ble_for_local';
  static const _keySwitchDefaultsV1 = 'cst1pot_switch_defaults_v1';
  static const _keyRemoteVpnCommands = 'cst1pot_remote_vpn_commands';
  static const _keySendCookData = 'cst1pot_send_cook_data';
  static const _keyBackgroundRefresh = 'cst1pot_background_refresh_enabled';
  static const _keyNotifyAllowed = 'cst1pot_notify_allowed';
  static const _keyNotifyRecipe = 'cst1pot_notify_recipe';
  static const _keyNotifyFireOut = 'cst1pot_notify_fire_out';
  static const _keyNotifyTemp = 'cst1pot_notify_temp';
  static const _keyNotifyPellet = 'cst1pot_notify_pellet';
  static const _keyEmailVerified = 'cst1pot_email_verified';
  static const _keyPortalSignInAt = 'cst1pot_portal_signin_at_ms';
  static const _keyPortalSignInOk = 'cst1pot_portal_signin_ok';
  static const _keyPortalSignInMsg = 'cst1pot_portal_signin_msg';
  static const _keyCloudAppUser = 'cst1pot_cloud_app_user';
  static const _keyCloudAppPass = 'cst1pot_cloud_app_pass';
  static const _keyLocalMqttGrillIds = 'cst1pot_local_mqtt_grill_ids';
  static const _keyTempsGraphSource = 'cst1pot_temps_graph_source';
  static const _keyAllTempsEnabled = 'cst1pot_all_temps_enabled';
  static const _keyAllTempsPalette = 'cst1pot_all_temps_palette';
  static const _keyAllTempsKnownCloud = 'cst1pot_all_temps_known_cloud';
  static const _keyInternalProbeNames = 'cst1pot_internal_probe_names';
  static const _keyPrimeCustomSeconds = 'cst1pot_prime_custom_s';
  static const primeCustomSecondsDefault = 350;
  static const _keyTempsGraphSourcePrefix = 'cst1pot_temps_graph_source:';
  static const _keyCloudNetPrefix = 'cst1pot_cloud_net:';

  static Future<SharedPreferences> sharedPreferences() =>
      SharedPreferences.getInstance();

  /// Saved Utilities prime duration. Missing or out of range stays 350 s.
  static Future<int> loadPrimeCustomSeconds() async {
    final p = await SharedPreferences.getInstance();
    final v = p.getInt(_keyPrimeCustomSeconds);
    if (v == null || v < 1 || v > 600) return primeCustomSecondsDefault;
    return v;
  }

  static Future<void> savePrimeCustomSeconds(int seconds) async {
    var s = seconds;
    if (s < 1) s = 1;
    if (s > 600) s = 600;
    final p = await SharedPreferences.getInstance();
    await p.setInt(_keyPrimeCustomSeconds, s);
  }

  /// Migrate legacy HA host/IP into [loadHomeAssistantBaseUrl] format.
  static Future<void> migrateLegacyHomeAssistantPrefs() async {
    final p = await SharedPreferences.getInstance();
    final legacy = p.getString(_legacyKeyHaIp)?.trim();
    if (legacy == null || legacy.isEmpty) return;
    final cur = p.getString(_keyHaBaseUrl)?.trim();
    if (cur == null || cur.isEmpty) {
      await p.setString(_keyHaBaseUrl, normalizeHomeAssistantBaseUrl(legacy));
    }
    await p.remove(_legacyKeyHaIp);
  }

  static String normalizeHomeAssistantBaseUrl(String raw) {
    var t = raw.trim();
    if (t.isEmpty) return '';
    if (!t.contains('://')) {
      t = 'http://$t';
    }
    final uri = Uri.tryParse(t);
    if (uri == null || uri.host.isEmpty) return t;
    if (uri.hasPort) {
      return '${uri.scheme}://${uri.host}:${uri.port}';
    }
    return '${uri.scheme}://${uri.host}:8123';
  }

  static Future<String?> loadHomeAssistantBaseUrl() async {
    await migrateLegacyHomeAssistantPrefs();
    final p = await SharedPreferences.getInstance();
    final u = p.getString(_keyHaBaseUrl)?.trim();
    if (u == null || u.isEmpty) return null;
    return normalizeHomeAssistantBaseUrl(u);
  }

  static Future<void> saveHomeAssistantBaseUrl(String raw) async {
    final p = await SharedPreferences.getInstance();
    final n = normalizeHomeAssistantBaseUrl(raw);
    if (n.isEmpty) {
      await p.remove(_keyHaBaseUrl);
      return;
    }
    await p.setString(_keyHaBaseUrl, n);
  }

  static Future<void> clearHomeAssistantBaseUrl() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyHaBaseUrl);
  }

  static String _splitCmdSeqKey(String deviceId) =>
      'cst1pot_split_cmd_seq:${deviceId.trim().toLowerCase()}';

  /// Monotonic 2-CPU MQTT cmd_id (S3 dedupes; must not restart at 1).
  static Future<int> loadSplitCmdSeq(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return 0;
    final p = await SharedPreferences.getInstance();
    return p.getInt(_splitCmdSeqKey(id)) ?? 0;
  }

  static Future<void> saveSplitCmdSeq(String deviceId, int seq) async {
    final id = deviceId.trim();
    if (id.isEmpty || seq <= 0) return;
    final p = await SharedPreferences.getInstance();
    await p.setInt(_splitCmdSeqKey(id), seq);
  }

  static Future<bool> isSetupDone() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keySetupDone) ?? false;
  }

  static Future<bool> loadDemoWithoutGrill() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyDemoWithoutGrill) ?? false;
  }

  static Future<void> markDemoWithoutGrill() async {
    final p = await SharedPreferences.getInstance();
    await clearMandatoryBleSetup();
    await p.setBool(_keyDemoWithoutGrill, true);
  }

  static Future<void> clearDemoWithoutGrill() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyDemoWithoutGrill);
  }

  static Future<bool> loadMandatoryBleSetup() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyMandatoryBleSetup) ?? false;
  }

  static Future<void> markMandatoryBleSetup() async {
    final p = await SharedPreferences.getInstance();
    await clearDemoWithoutGrill();
    await p.setBool(_keyMandatoryBleSetup, true);
  }

  static Future<void> clearMandatoryBleSetup() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyMandatoryBleSetup);
  }

  static Future<bool> loadOnboardingPermissionsPrimerDone() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyOnboardingPermissionsPrimer) ?? false;
  }

  static Future<void> markOnboardingPermissionsPrimerDone() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyOnboardingPermissionsPrimer, true);
  }

  static Future<void> saveOnboardingStep(OnboardingStep step) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyOnboardingStep, step.name);
  }

  static Future<OnboardingStep?> loadOnboardingStep() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_keyOnboardingStep);
    if (raw == null || raw.isEmpty) return null;
    for (final s in OnboardingStep.values) {
      if (s.name == raw) return s;
    }
    return null;
  }

  static Future<void> clearOnboardingStep() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyOnboardingStep);
  }

  /// A QR join can reach the controller. Leaves the temperature unit choice alone.
  static Future<void> markJoinedHost(String host) async {
    final p = await SharedPreferences.getInstance();
    await clearDemoWithoutGrill();
    await clearMandatoryBleSetup();
    await saveHostFromBle(host);
    await p.setBool(_keySetupDone, true);
    await p.setString(_keyOnboardingStep, OnboardingStep.done.name);
  }

  static Future<void> markSetupDone({
    required String host,
    String? mqttBroker,
    int? mqttPort,
    String? mqttUser,
    String? mqttPass,
    String? mqttId,
  }) async {
    final p = await SharedPreferences.getInstance();
    await clearDemoWithoutGrill();
    await clearMandatoryBleSetup();
    await saveUserChoseCelsius(false);
    await saveHostFromBle(host);
    await p.setBool(_keySetupDone, true);
    if (mqttBroker != null) await p.setString(_keyMqttBroker, mqttBroker);
    if (mqttPort != null) await p.setInt(_keyMqttPort, mqttPort);
    if (mqttUser != null) await p.setString(_keyMqttUser, mqttUser);
    if (mqttPass != null) await p.setString(_keyMqttPass, mqttPass);
    if (mqttId != null) await p.setString(_keyMqttId, mqttId);
  }

  /// Retired `chain-smoker-1pot` mDNS -> `chainsmoker1pot-XXXX.local`.
  static Future<void> migrateLegacyLanHost() async {
    final p = await SharedPreferences.getInstance();
    final host = p.getString(_keyHost)?.trim() ?? '';
    if (host.isEmpty) return;
    final lower = host.toLowerCase();
    if (!lower.contains('chain-smoker-1pot') &&
        !lower.contains('chain_smoker_1pot')) {
      return;
    }
    final mqttId = p.getString(_keyMqttId)?.trim();
    String replacement;
    if (mqttId != null && LanHost.looksLikeUnitHost(mqttId)) {
      replacement = LanHost.withLocalSuffix(mqttId);
      if (replacement != host) {
        await saveHost(replacement);
      }
      return;
    }
    await _clearLanHostPrefs(p);
  }

  /// Drop bench placeholders and any hostname that was never confirmed over BLE.
  static Future<void> purgeUntrustedLanHost() async {
    final p = await SharedPreferences.getInstance();
    final host = await loadHost();
    if (host == null || host.trim().isEmpty) return;
    final verified = p.getBool(_keyHostBleVerified) ?? false;
    if (!verified || isBenchPlaceholderHost(host)) {
      await _clearLanHostPrefs(p);
      await p.setBool(_keySetupDone, false);
    }
  }

  static Future<void> _clearLanHostPrefs(SharedPreferences p) async {
    await p.remove(_keyHost);
    await p.remove('cs1pot_host');
    await p.remove(_keyHostBleVerified);
  }

  /// Persist LAN hostname only after BLE advert / CFG HOST / provision flow.
  static Future<void> saveHostFromBle(String host) async {
    final display = LanHost.normalizeDisplay(host);
    if (display == null || display.isEmpty) return;
    if (isBenchPlaceholderHost(display)) return;
    final id = LanHost.esphomeDeviceName(display);
    if (!LanHost.isMacUnitHost(id) && !LanHost.looksLikeUnitHost(id)) {
      return;
    }
    await saveHost(display);
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyHostBleVerified, true);
  }

  static Future<bool> hasBleVerifiedHost() async {
    final h = await loadTrustedHost();
    return h != null && h.trim().isNotEmpty;
  }

  /// Saved mDNS hostname only when [saveHostFromBle] has run at least once.
  static Future<String?> loadTrustedHost() async {
    final p = await SharedPreferences.getInstance();
    if (!(p.getBool(_keyHostBleVerified) ?? false)) return null;
    final host = await loadHost();
    if (host == null || host.trim().isEmpty) return null;
    if (isBenchPlaceholderHost(host)) return null;
    return host;
  }

  static Future<String?> loadHost() async {
    final p = await SharedPreferences.getInstance();
    var host = p.getString(_keyHost);
    if (host == null || host.trim().isEmpty) {
      final legacy = p.getString('cs1pot_host');
      if (legacy != null && legacy.trim().isNotEmpty) {
        host = legacy.trim();
        await p.setString(_keyHost, host);
      }
    }
    return host;
  }

  static Future<void> saveHost(String host) async {
    final p = await SharedPreferences.getInstance();
    final h = host.trim();
    if (h.isEmpty) return;
    await p.setString(_keyHost, h);
    await p.setString('cs1pot_host', h);
  }

  static Future<String?> loadSmokerDisplayName() async {
    final p = await SharedPreferences.getInstance();
    final n = p.getString(_keySmokerDisplayName)?.trim();
    if (n == null || n.isEmpty) return null;
    return n;
  }

  static Future<void> saveSmokerDisplayName(String name) async {
    final p = await SharedPreferences.getInstance();
    final n = name.trim();
    if (n.isEmpty) {
      await p.remove(_keySmokerDisplayName);
      return;
    }
    await p.setString(_keySmokerDisplayName, n);
  }

  static Future<void> clearSmokerDisplayName() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keySmokerDisplayName);
  }

  static String _smokerDisplayNameDeviceKey(String deviceId) {
    final id = LanHost.normalizeDeviceId(deviceId) ??
        deviceId.trim().toLowerCase();
    return 'cst1pot_smoker_display_name:$id';
  }

  /// Friendly name for one controller (not the active-slot global).
  static Future<String?> loadSmokerDisplayNameForDevice(String deviceId) async {
    final p = await SharedPreferences.getInstance();
    final n = p.getString(_smokerDisplayNameDeviceKey(deviceId))?.trim();
    if (n == null || n.isEmpty) return null;
    return n;
  }

  static Future<void> saveSmokerDisplayNameForDevice(
    String deviceId,
    String name,
  ) async {
    final p = await SharedPreferences.getInstance();
    final id = deviceId.trim();
    final n = name.trim();
    if (id.isEmpty) return;
    if (n.isEmpty) {
      await p.remove(_smokerDisplayNameDeviceKey(id));
      return;
    }
    await p.setString(_smokerDisplayNameDeviceKey(id), n);
  }

  static Future<void> clearSmokerDisplayNameForDevice(String deviceId) async {
    final p = await SharedPreferences.getInstance();
    final id = deviceId.trim();
    if (id.isEmpty) return;
    await p.remove(_smokerDisplayNameDeviceKey(id));
  }

  /// Clear LAN host when switching to an unprovisioned profile (keep other keys).
  static Future<void> clearLanHostForSwitch() async {
    final p = await SharedPreferences.getInstance();
    await _clearLanHostPrefs(p);
  }

  static String _lastLanIpDeviceKey(String deviceId) =>
      'cst1pot_last_lan_ip:${deviceId.trim().toLowerCase()}';

  static String _verifiedLanIpDeviceKey(String deviceId) =>
      'cst1pot_verified_lan_ip:${deviceId.trim().toLowerCase()}';


  /// IPv4 confirmed by matching `device_id` on cst/live for this controller.
  static Future<String?> loadVerifiedLanIpForDevice(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final ip = p.getString(_verifiedLanIpDeviceKey(id));
    if (ip == null || ip.trim().isEmpty) return null;
    return ip.trim();
  }

  static Future<String?> loadVerifiedLanIpForActiveDevice() async {
    final id = await _activeMqttDeviceId();
    if (id == null || id.isEmpty) return null;
    return loadVerifiedLanIpForDevice(id);
  }

  static Future<void> saveVerifiedLanIp(String deviceId, String ip) async {
    final id = deviceId.trim();
    final v = ip.trim();
    if (id.isEmpty || !LanHost.isIpv4(v)) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_verifiedLanIpDeviceKey(id), v);
    await saveLastLanIp(v, deviceId: id);
  }

  static Future<void> clearVerifiedLanIpForDevice(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.remove(_verifiedLanIpDeviceKey(id));
  }


  static Future<String?> _activeMqttDeviceId() async {
    final id = (await loadNetworkPrefs())['mqttId']?.trim() ?? '';
    return id.isEmpty ? null : id;
  }

  static Future<String?> loadLastLanIp() async {
    final p = await SharedPreferences.getInstance();
    final ip = p.getString(_keyLastLanIp);
    if (ip == null || ip.trim().isEmpty) return null;
    return ip.trim();
  }

  /// Last grill IPv4 for multi-controller: keyed by [deviceId], not shared globally.
  static Future<String?> loadLastLanIpForDevice(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final ip = p.getString(_lastLanIpDeviceKey(id));
    if (ip == null || ip.trim().isEmpty) return null;
    return ip.trim();
  }

  /// Prefer per-device IP for the active profile; avoids dialing the wrong grill.
  static Future<String?> loadLastLanIpForActiveDevice() async {
    final id = await _activeMqttDeviceId();
    if (id != null && id.isNotEmpty) {
      return loadLastLanIpForDevice(id);
    }
    return loadLastLanIp();
  }

  static Future<void> saveLastLanIp(String ip, {String? deviceId}) async {
    final p = await SharedPreferences.getInstance();
    final v = ip.trim();
    if (v.isEmpty) return;
    final id = deviceId?.trim() ?? '';
    if (id.isNotEmpty) {
      await p.setString(_lastLanIpDeviceKey(id), v);
      return;
    }
    await p.setString(_keyLastLanIp, v);
  }

  static Future<void> clearLastLanIpForDevice(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.remove(_lastLanIpDeviceKey(id));
  }

  static Future<void> clearLastLanIp() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyLastLanIp);
    final id = await _activeMqttDeviceId();
    if (id != null && id.isNotEmpty) {
      await clearLastLanIpForDevice(id);
    }
  }

  /// Address typed on the phone. When set, the app connects only to this IP.
  static Future<String?> loadManualLanIp() async {
    final p = await SharedPreferences.getInstance();
    final ip = p.getString(_keyManualLanIp);
    if (ip == null || ip.trim().isEmpty) return null;
    return ip.trim();
  }

  static Future<void> saveManualLanIp(String ip) async {
    final p = await SharedPreferences.getInstance();
    final v = ip.trim();
    if (v.isEmpty) {
      await p.remove(_keyManualLanIp);
      return;
    }
    await p.setString(_keyManualLanIp, v);
  }

  static Future<void> clearManualLanIp() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyManualLanIp);
  }

  static Future<String?> loadTailnetHost() async {
    final p = await SharedPreferences.getInstance();
    final ip = p.getString(_keyTailnetHost);
    if (ip == null || ip.trim().isEmpty) return null;
    return ip.trim();
  }

  static Future<void> saveTailnetHost(String ip) async {
    final p = await SharedPreferences.getInstance();
    final v = ip.trim();
    if (v.isEmpty) {
      await p.remove(_keyTailnetHost);
      return;
    }
    await p.setString(_keyTailnetHost, v);
  }

  static Future<void> clearTailnetHost() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyTailnetHost);
  }

  static Future<bool> savePhoneTailscaleAuthKey(String key) async {
    final p = await SharedPreferences.getInstance();
    final v = TailscaleRemoteProvision.normalizeAuthKey(key);
    if (!TailscaleRemoteProvision.isPhoneEnrollKey(v)) return false;
    await p.setString(_keyPhoneTailscaleAuthKey, v);
    return true;
  }

  static Future<void> clearPhoneNodeHostname() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyPhoneNodeHost);
  }

  static Future<String?> loadPhoneTailscaleAuthKey() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyPhoneTailscaleAuthKey);
    if (s == null || !TailscaleRemoteProvision.isPhoneEnrollKey(s)) return null;
    return s;
  }

  static Future<void> clearPhoneTailscaleAuthKey() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyPhoneTailscaleAuthKey);
  }

  /// Remote access wizard: 0 = start, 5 = finished (see [TailscaleSetupWizard]).
  static Future<int> loadTailscaleSetupStep() async {
    final p = await SharedPreferences.getInstance();
    return p.getInt(_keyTailscaleSetupStep) ?? 0;
  }

  static Future<void> saveTailscaleSetupStep(int step) async {
    final p = await SharedPreferences.getInstance();
    final clamped = step.clamp(0, 5);
    await p.setInt(_keyTailscaleSetupStep, clamped);
  }

  static Future<bool> loadPhoneTunnelJoined() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_keyPhoneTunnelJoined) ?? false) return true;
    // Prefs wiped by a reinstall: the Keychain copy (and native tsnet state backup) remain.
    final kc = await SecurePrefs.readPhoneTunnelJoined();
    if (kc) await p.setBool(_keyPhoneTunnelJoined, true);
    return kc;
  }

  static Future<void> savePhoneTunnelJoined(bool joined) async {
    final p = await SharedPreferences.getInstance();
    if (joined) {
      await p.setBool(_keyPhoneTunnelJoined, true);
    } else {
      await p.remove(_keyPhoneTunnelJoined);
    }
    await SecurePrefs.writePhoneTunnelJoined(joined);
  }

  static bool _isPhoneNodeHost(String host) {
    return host.startsWith('cst-phone-') ||
        RegExp(r'^chainsmoker1pot-[0-9a-f]{4}-phone$').hasMatch(host);
  }

  static Future<void> savePhoneNodeHostname(String host) async {
    final v = host.trim().toLowerCase();
    if (!_isPhoneNodeHost(v)) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyPhoneNodeHost, v);
  }

  static Future<String> loadOrCreatePhoneNodeHostname() async {
    final p = await SharedPreferences.getInstance();
    // Keychain first: it survives reinstalls, so the suffix never changes per install.
    final kc = (await SecurePrefs.readPhoneNodeHost())?.trim() ?? '';
    if (_isPhoneNodeHost(kc)) {
      if (p.getString(_keyPhoneNodeHost) != kc) await p.setString(_keyPhoneNodeHost, kc);
      return kc;
    }
    final saved = p.getString(_keyPhoneNodeHost)?.trim() ?? '';
    if (_isPhoneNodeHost(saved)) {
      await SecurePrefs.writePhoneNodeHost(saved);
      return saved;
    }
    final n = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final host = 'cst-phone-${n.substring(n.length - 6)}';
    await p.setString(_keyPhoneNodeHost, host);
    await SecurePrefs.writePhoneNodeHost(host);
    return host;
  }

  /// Stable on-grill MQTT client id (one per phone install; not per TCP session).
  static Future<String> lanMqttClientId() async {
    final host = await loadOrCreatePhoneNodeHostname();
    final suffix = host.replaceFirst(RegExp(r'^cst-phone-'), '');
    return 'cst-iphone-$suffix';
  }

  static String? _grillMqttIdFromHost(String host) {
    final trimmed = host.trim();
    if (trimmed.isEmpty) return null;
    return LanHost.canonicalUnitHost(
      savedHost: trimmed,
      grillLanHostname: trimmed,
    );
  }

  static Future<void> _ensureMqttPassMigrated(SharedPreferences p) async {
    await SecurePrefs.migrateLegacyMqttPasswords(_keyLocalMqttPassPrefix, p);
    for (final key in p.getKeys()) {
      if (!key.startsWith(_keyLocalMqttUserPrefix)) continue;
      final hostKey = key.substring(_keyLocalMqttUserPrefix.length);
      final user = p.getString(key)?.trim() ?? '';
      final pass = await SecurePrefs.readMqttPass(hostKey) ?? '';
      if (user.isEmpty || pass.isEmpty) continue;
      final grillId = _grillMqttIdFromHost(hostKey) ?? hostKey;
      await SecurePrefs.writeGrillMqttUser(grillId, user);
      await SecurePrefs.writeGrillMqttPass(grillId, pass);
      await p.remove(key);
      await SecurePrefs.deleteMqttPass(hostKey);
    }
  }

  static Future<void> saveLocalMqttCreds(
    String hostOrGrillId, {
    required String user,
    required String pass,
  }) async {
    final grillId = _grillMqttIdFromHost(hostOrGrillId) ?? hostOrGrillId.trim();
    if (grillId.isEmpty) return;
    await _ensureMqttPassMigrated(await SharedPreferences.getInstance());
    await SecurePrefs.writeGrillMqttUser(grillId, user.trim());
    await SecurePrefs.writeGrillMqttPass(grillId, pass);
    final p = await SharedPreferences.getInstance();
    final ids = p.getStringList(_keyLocalMqttGrillIds) ?? [];
    if (!ids.contains(grillId)) {
      ids.add(grillId);
      await p.setStringList(_keyLocalMqttGrillIds, ids);
    }
  }

  static Future<({String user, String pass})?> loadLocalMqttCreds(
    String hostOrGrillId,
  ) async {
    final grillId = _grillMqttIdFromHost(hostOrGrillId);
    if (grillId == null || grillId.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    await _ensureMqttPassMigrated(p);
    final user = (await SecurePrefs.readGrillMqttUser(grillId))?.trim() ?? '';
    final pass = await SecurePrefs.readGrillMqttPass(grillId) ?? '';
    if (user.isEmpty || pass.isEmpty) return null;
    return (user: user, pass: pass);
  }

  /// Any LAN MQTT user/pass saved on the phone (for VPN when BLE is off).
  static Future<({String user, String pass})?> loadAnyLocalMqttCreds() async {
    final all = await loadAllLocalMqttCreds();
    if (all.isEmpty) return null;
    final first = all.first;
    return (user: first.user, pass: first.pass);
  }

  static Future<List<({String grillId, String user, String pass})>>
      loadAllLocalMqttCreds() async {
    final p = await SharedPreferences.getInstance();
    await _ensureMqttPassMigrated(p);
    final out = <({String grillId, String user, String pass})>[];
    final ids = <String>{
      ...?p.getStringList(_keyLocalMqttGrillIds),
    };
    final host = p.getString(_keyHost)?.trim();
    final mqttId = p.getString(_keyMqttId)?.trim();
    for (final raw in [host, mqttId]) {
      final id = raw == null ? null : _grillMqttIdFromHost(raw);
      if (id != null && id.isNotEmpty) ids.add(id);
    }
    for (final grillId in ids) {
      final creds = await loadLocalMqttCreds(grillId);
      if (creds == null) continue;
      out.add((grillId: grillId, user: creds.user, pass: creds.pass));
    }
    return out;
  }

  /// Drop stale per-controller LAN MQTT login saved from an older app/firmware pair.
  static Future<void> clearLocalMqttCreds(String hostOrGrillId) async {
    final grillId = _grillMqttIdFromHost(hostOrGrillId) ?? hostOrGrillId.trim();
    if (grillId.isEmpty) return;
    await SecurePrefs.deleteGrillMqttCreds(grillId);
    final p = await SharedPreferences.getInstance();
    final ids = p.getStringList(_keyLocalMqttGrillIds) ?? [];
    if (ids.remove(grillId)) {
      await p.setStringList(_keyLocalMqttGrillIds, ids);
    }
  }

  static Future<String?> loadPhoneNodeHostname() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_keyPhoneNodeHost)?.trim() ?? '';
    return saved.isEmpty ? null : saved;
  }

  static String _cloudNetKey(String deviceId) =>
      '$_keyCloudNetPrefix${deviceId.trim()}';

  static Future<Map<String, String>> _loadCloudNetBlob(String deviceId) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_cloudNetKey(deviceId));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
        );
      }
    } catch (_) {}
    return {};
  }

  static Future<void> _saveCloudNetBlob(
    String deviceId,
    Map<String, String> fields,
  ) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_cloudNetKey(id), jsonEncode(fields));
  }

  static Future<void> saveNetworkPrefs({
    String? mqttBroker,
    int? mqttPort,
    String? mqttUser,
    String? mqttPass,
    String? mqttId,
    String? deviceId,
  }) async {
    final p = await SharedPreferences.getInstance();
    if (mqttBroker != null) await p.setString(_keyMqttBroker, mqttBroker);
    if (mqttPort != null) await p.setInt(_keyMqttPort, mqttPort);
    if (mqttUser != null) await p.setString(_keyMqttUser, mqttUser);
    if (mqttPass != null) await p.setString(_keyMqttPass, mqttPass);
    if (mqttId != null) await p.setString(_keyMqttId, mqttId);

    final id = deviceId?.trim() ?? (await loadNetworkPrefs())['mqttId'] ?? '';
    if (id.isEmpty) return;
    final blob = await _loadCloudNetBlob(id);
    if (mqttBroker != null) blob['mqttBroker'] = mqttBroker;
    if (mqttPort != null) blob['mqttPort'] = '$mqttPort';
    if (mqttUser != null) blob['mqttUser'] = mqttUser;
    if (mqttId != null) blob['mqttId'] = mqttId;
    await _saveCloudNetBlob(id, blob);
    if (mqttPass != null && mqttPass.isNotEmpty) {
      await SecurePrefs.writeCloudMqttPass(id, mqttPass);
    }
  }

  static Future<Map<String, String>> loadNetworkPrefsForDevice(
    String deviceId,
  ) async {
    final id = deviceId.trim();
    final blob = await _loadCloudNetBlob(id);
    final pass = await SecurePrefs.readCloudMqttPass(id) ?? '';
    return {
      'mqttBroker': blob['mqttBroker'] ?? '',
      'mqttPort': blob['mqttPort'] ?? '8884',
      'mqttUser': blob['mqttUser'] ?? '',
      'mqttPass': pass,
      'mqttId': blob['mqttId']?.isNotEmpty == true ? blob['mqttId']! : id,
    };
  }

  static Future<String?> loadLastWifiSsid() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyLastWifiSsid);
    if (s == null || s.isEmpty) return null;
    return s;
  }

  static Future<void> saveLastWifiSsid(String ssid) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyLastWifiSsid, ssid);
  }

  static Future<String?> loadLastWifiPass() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyLastWifiPass);
    if (s == null || s.isEmpty) return null;
    return s;
  }

  static Future<void> saveLastWifiPass(String pass) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyLastWifiPass, pass);
  }

  /// Password previously entered for this exact access point.
  static Future<String?> loadWifiPassForSsid(String ssid) async {
    final name = ssid.trim();
    if (name.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_keyWifiBySsid);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final hit = decoded[name];
          if (hit is String && hit.isNotEmpty) return hit;
        }
      } catch (_) {}
    }
    final lastSsid = p.getString(_keyLastWifiSsid)?.trim();
    final lastPass = p.getString(_keyLastWifiPass);
    if (lastSsid == name && lastPass != null && lastPass.isNotEmpty) {
      return lastPass;
    }
    return null;
  }

  /// Remember the password for [ssid] so the next pair on that network can send it.
  static Future<void> saveWifiForSsid(String ssid, String pass) async {
    final name = ssid.trim();
    if (name.isEmpty || pass.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final map = <String, String>{};
    final raw = p.getString(_keyWifiBySsid);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key is String &&
                value is String &&
                key.isNotEmpty &&
                value.isNotEmpty) {
              map[key] = value;
            }
          }
        }
      } catch (_) {}
    }
    map[name] = pass;
    await p.setString(_keyWifiBySsid, jsonEncode(map));
    await p.setString(_keyLastWifiSsid, name);
    await p.setString(_keyLastWifiPass, pass);
  }

  static Future<Map<String, String>> loadNetworkPrefs() async {
    final p = await SharedPreferences.getInstance();
    return {
      'mqttBroker': p.getString(_keyMqttBroker) ?? '',
      'mqttPort': '${p.getInt(_keyMqttPort) ?? 8884}',
      'mqttUser': p.getString(_keyMqttUser) ?? '',
      'mqttPass': p.getString(_keyMqttPass) ?? '',
      'mqttId': p.getString(_keyMqttId) ?? '',
    };
  }

  static Future<void> saveNotifyCellPhone(String phone) async {
    final p = await SharedPreferences.getInstance();
    final number = phone.trim();
    if (number.isEmpty) {
      await p.remove(_keyNotifyCellPhone);
      return;
    }
    await p.setString(_keyNotifyCellPhone, number);
  }

  static Future<String?> loadNotifyCellPhone() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyNotifyCellPhone)?.trim() ?? '';
    return s.isEmpty ? null : s;
  }

  static Future<void> savePortalAccount({
    required String email,
    String? portalUrl,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyPortalEmail, email.trim());
    if (portalUrl != null && portalUrl.trim().isNotEmpty) {
      await p.setString(_keyPortalUrl, portalUrl.trim());
    }
  }

  static Future<String?> loadPortalUrl() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyPortalUrl);
    if (s == null || s.trim().isEmpty) return null;
    final trimmed = s.trim();
    if (trimmed.contains('metalseed.net')) {
      await p.setString(_keyPortalUrl, PortalApi.defaultBase);
      return PortalApi.defaultBase;
    }
    return trimmed;
  }

  static Future<String?> loadPortalEmail() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyPortalEmail);
    if (s == null || s.trim().isEmpty) return null;
    return s.trim();
  }

  static Future<void> clearSetup() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keySetupDone);
  }

  static const _keyUserChoseCelsius = 'cst1pot_user_chose_celsius';

  static Future<bool> loadUserChoseCelsius() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyUserChoseCelsius) ?? false;
  }

  static Future<void> saveUserChoseCelsius(bool chose) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyUserChoseCelsius, chose);
  }

  static String _grillPortalCredsKey(String deviceId) =>
      'cst1pot_grill_portal_creds:${deviceId.trim()}';

  static Future<bool?> loadGrillPortalCredsPushed(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final key = _grillPortalCredsKey(id);
    if (!p.containsKey(key)) return null;
    return p.getBool(key);
  }

  static Future<void> saveGrillPortalCredsPushed(
    String deviceId,
    bool pushed,
  ) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_grillPortalCredsKey(id), pushed);
  }

  /// After controller factory reset: drop LAN host so BLE setup runs again.
  static Future<bool> loadWifiEverConnected() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyWifiEverConnected) ?? false;
  }

  static Future<void> saveWifiEverConnected() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyWifiEverConnected, true);
  }

  /// First open of this app turns both switches on. A later off stays off.
  /// Signing out of the portal still turns Send cook data off.
  static Future<void> _ensureSwitchesDefaultOn() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_keySwitchDefaultsV1) == true) return;
    await p.setBool(_keyUseBleForLocal, true);
    await p.setBool(_keySendCookData, true);
    await p.setBool(_keySwitchDefaultsV1, true);
  }

  static Future<bool> loadUseBleForLocal() async {
    await _ensureSwitchesDefaultOn();
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyUseBleForLocal) ?? true;
  }

  static Future<void> saveUseBleForLocal(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyUseBleForLocal, on);
  }

  static Future<bool> loadRemoteVpnCommands() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyRemoteVpnCommands) ?? false;
  }

  static Future<void> saveRemoteVpnCommands(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyRemoteVpnCommands, on);
  }

  static Future<bool> loadSendCookData() async {
    await _ensureSwitchesDefaultOn();
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keySendCookData) ?? true;
  }

  static Future<void> saveSendCookData(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keySendCookData, on);
  }

  static Future<bool> loadBackgroundRefreshEnabled() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyBackgroundRefresh) ?? true;
  }

  static Future<void> saveBackgroundRefreshEnabled(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyBackgroundRefresh, on);
  }

  static Future<bool> loadNotifyAllowed() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyNotifyAllowed) ?? true;
  }

  static Future<void> saveNotifyAllowed(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyNotifyAllowed, on);
  }

  static Future<bool> loadNotifyRecipe() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyNotifyRecipe) ?? true;
  }

  static Future<void> saveNotifyRecipe(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyNotifyRecipe, on);
  }

  static Future<bool> loadNotifyFireOut() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyNotifyFireOut) ?? true;
  }

  static Future<void> saveNotifyFireOut(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyNotifyFireOut, on);
  }

  static Future<bool> loadNotifyTemp() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyNotifyTemp) ?? true;
  }

  static Future<void> saveNotifyTemp(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyNotifyTemp, on);
  }

  static Future<bool> loadNotifyPellet() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyNotifyPellet) ?? true;
  }

  static Future<void> saveNotifyPellet(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyNotifyPellet, on);
  }

  static Future<bool> loadEmailVerified() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_keyEmailVerified) ?? false;
  }

  static Future<void> saveEmailVerified(bool on) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_keyEmailVerified, on);
  }

  /// Last Online portal sign-in attempt from this phone (API login / register).
  static Future<void> savePortalSignInAttempt({
    required bool success,
    required String message,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_keyPortalSignInAt, DateTime.now().millisecondsSinceEpoch);
    await p.setBool(_keyPortalSignInOk, success);
    await p.setString(_keyPortalSignInMsg, message.trim());
  }

  static Future<PortalSignInAttempt?> loadPortalSignInAttempt() async {
    final p = await SharedPreferences.getInstance();
    if (!p.containsKey(_keyPortalSignInAt)) return null;
    final ms = p.getInt(_keyPortalSignInAt);
    if (ms == null) return null;
    return PortalSignInAttempt(
      at: DateTime.fromMillisecondsSinceEpoch(ms),
      success: p.getBool(_keyPortalSignInOk) ?? false,
      message: p.getString(_keyPortalSignInMsg)?.trim() ?? '',
    );
  }

  /// True when portal bind returned MQTT creds saved on the phone.
  static Future<bool> phoneHasPortalMqttCreds() async {
    final prefs = await loadNetworkPrefs();
    final broker = prefs['mqttBroker']?.trim() ?? '';
    final user = prefs['mqttUser']?.trim() ?? '';
    final pass = prefs['mqttPass'] ?? '';
    final deviceId = prefs['mqttId']?.trim() ?? '';
    return broker.isNotEmpty &&
        user.isNotEmpty &&
        pass.isNotEmpty &&
        deviceId.isNotEmpty;
  }

  /// Short label for Settings -> Connection -> Online portal row.
  static Future<String> portalHubStatusLine() async {
    final email = (await loadPortalEmail())?.trim() ?? '';
    if (email.isEmpty) return 'Not signed in';
    final attempt = await loadPortalSignInAttempt();
    final hasMqtt = await phoneHasPortalMqttCreds();
    final verified = await loadEmailVerified();
    if (attempt != null && !attempt.success) {
      return 'Sign-in failed';
    }
    if (!verified) return 'Confirm email';
    if (!hasMqtt) return 'Sign-in incomplete';
    return 'Signed in';
  }

  /// Drops Online portal sign-in on this phone. Grill pairing and LAN MQTT stay.
  static Future<void> clearOnlinePortalAccount({String? deviceId}) async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_keyPortalEmail);
    await p.remove(_keyEmailVerified);
    await p.remove(_keyPortalSignInAt);
    await p.remove(_keyPortalSignInOk);
    await p.remove(_keyPortalSignInMsg);
    await p.remove(_keyCloudAppUser);
    await p.remove(_keyCloudAppPass);
    await p.remove(_keyMqttBroker);
    await p.remove(_keyMqttPort);
    await p.remove(_keyMqttUser);
    await p.remove(_keyMqttPass);
    await p.remove(_keyMqttId);
    await p.setBool(_keySendCookData, false);
    final id = deviceId?.trim();
    if (id != null && id.isNotEmpty) {
      await p.remove(_grillPortalCredsKey(id));
      await p.remove(_cloudNetKey(id));
      await SecurePrefs.deleteCloudMqttCreds(id);
    }
    await SecurePrefs.clearPortalSession();
  }

  static const _keyPortalAccountResetV2 = 'cst1pot_portal_account_reset_v2';

  /// One-time wipe for builds that used [DevPortalPrefill] or saved test creds.
  static Future<void> runPortalAccountResetOnce() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_keyPortalAccountResetV2) == true) return;
    await clearOnlinePortalAccount();
    await p.setBool(_keyPortalAccountResetV2, true);
  }

  static String _cloudAppDeviceKey(String deviceId) =>
      'cst1pot_cloud_app:${deviceId.trim()}';

  static Future<void> saveCloudAppCreds({
    required String username,
    required String password,
    String? deviceId,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyCloudAppUser, username);
    await p.setString(_keyCloudAppPass, password);
    final id = deviceId?.trim() ?? '';
    if (id.isEmpty) return;
    await p.setString(
      _cloudAppDeviceKey(id),
      jsonEncode({'u': username, 'p': password}),
    );
  }

  /// App read login saved for this controller. The global pair is used only
  /// when its username belongs to this controller.
  static Future<(String, String)?> loadCloudAppCredsForDevice(
    String deviceId,
  ) async {
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_cloudAppDeviceKey(id));
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final user = decoded['u']?.toString().trim() ?? '';
          final pass = decoded['p']?.toString() ?? '';
          if (user.isNotEmpty && pass.isNotEmpty) return (user, pass);
        }
      } catch (_) {}
    }
    final global = await loadCloudAppCreds();
    if (global == null) return null;
    if (!PhoneLinkPolicy.isCloudAppReaderUser(global.$1, id)) return null;
    return global;
  }

  static Future<(String, String)?> loadCloudAppCreds() async {
    final p = await SharedPreferences.getInstance();
    final user = p.getString(_keyCloudAppUser)?.trim() ?? '';
    final pass = p.getString(_keyCloudAppPass) ?? '';
    if (user.isEmpty || pass.isEmpty) return null;
    return (user, pass);
  }

  static Future<void> saveTempsGraphSource(String sourceId) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_keyTempsGraphSource, sourceId.trim());
  }

  static Future<String?> loadTempsGraphSource() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_keyTempsGraphSource);
    if (s == null || s.trim().isEmpty) return null;
    return s.trim();
  }

  static Future<void> saveAllTempsEnabledSeries(Set<String> ids) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_keyAllTempsEnabled, ids.toList());
  }

  static Future<List<String>> loadAllTempsEnabledSeries() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_keyAllTempsEnabled) ?? const [];
  }

  static Future<void> saveAllTempsPalette(Set<String> ids) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_keyAllTempsPalette, ids.toList());
  }

  static Future<List<String>> loadAllTempsPalette() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_keyAllTempsPalette) ?? const [];
  }

  static String _allTempsEnabledDeviceKey(String deviceId) =>
      '$_keyAllTempsEnabled:${deviceId.trim()}';

  static String _allTempsPaletteDeviceKey(String deviceId) =>
      '$_keyAllTempsPalette:${deviceId.trim()}';

  static Future<void> saveAllTempsEnabledSeriesForDevice(
    String deviceId,
    Set<String> ids,
  ) async {
    final id = deviceId.trim();
    final p = await SharedPreferences.getInstance();
    if (id.isEmpty) {
      await p.setStringList(_keyAllTempsEnabled, ids.toList());
      return;
    }
    await p.setStringList(_allTempsEnabledDeviceKey(id), ids.toList());
  }

  static Future<List<String>> loadAllTempsEnabledSeriesForDevice(
    String deviceId,
  ) async {
    final id = deviceId.trim();
    final p = await SharedPreferences.getInstance();
    if (id.isEmpty) return loadAllTempsEnabledSeries();
    final per = p.getStringList(_allTempsEnabledDeviceKey(id));
    if (per != null && per.isNotEmpty) return per;
    return loadAllTempsEnabledSeries();
  }

  static Future<void> saveAllTempsPaletteForDevice(
    String deviceId,
    Set<String> ids,
  ) async {
    final id = deviceId.trim();
    final p = await SharedPreferences.getInstance();
    if (id.isEmpty) {
      await p.setStringList(_keyAllTempsPalette, ids.toList());
      return;
    }
    await p.setStringList(_allTempsPaletteDeviceKey(id), ids.toList());
  }

  static String _internalProbeNamesKey(String deviceId) {
    final id = deviceId.trim();
    if (id.isEmpty) return _keyInternalProbeNames;
    return '$_keyInternalProbeNames:$id';
  }

  /// Custom P1–P4 names for one controller. Missing keys stay P1–P4.
  static Future<Map<String, String>> loadInternalProbeNames(
    String deviceId,
  ) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_internalProbeNamesKey(deviceId));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, String>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! String) continue;
        if (!isControllerMeatProbeKey(key) && !key.startsWith('cloud:')) continue;
        final clean = isControllerMeatProbeKey(key)
            ? sanitizeControllerProbeName(value)
            : sanitizeInternalProbeName(value);
        if (clean != null) out[key] = clean;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveInternalProbeNames(
    String deviceId,
    Map<String, String> names,
  ) async {
    final p = await SharedPreferences.getInstance();
    final key = _internalProbeNamesKey(deviceId);
    final clean = <String, String>{};
    for (final entry in names.entries) {
      if (!isControllerMeatProbeKey(entry.key) && !entry.key.startsWith('cloud:')) {
        continue;
      }
      final value = isControllerMeatProbeKey(entry.key)
          ? sanitizeControllerProbeName(entry.value)
          : sanitizeInternalProbeName(entry.value);
      if (value != null) clean[entry.key] = value;
    }
    if (clean.isEmpty) {
      await p.remove(key);
      return;
    }
    await p.setString(key, jsonEncode(clean));
  }

  static bool _tempsColorKey(String key) {
    return key == 'chamber' ||
        key == 'firepot' ||
        key == 'set' ||
        isControllerMeatProbeKey(key) ||
        key.startsWith('cloud:');
  }

  static String _tempsSeriesColorsKey(String deviceId) {
    final id = deviceId.trim();
    if (id.isEmpty) return 'cst1pot_temps_series_colors';
    return 'cst1pot_temps_series_colors:$id';
  }

  static Future<Map<String, String>> loadTempsSeriesColors(String deviceId) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_tempsSeriesColorsKey(deviceId));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, String>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! String) continue;
        if (!_tempsColorKey(key)) continue;
        final hex = value.trim().toUpperCase();
        if (!tempsSeriesLookStoredOk(hex)) continue;
        out[key] = hex;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveTempsSeriesColors(
    String deviceId,
    Map<String, String> colors,
  ) async {
    final p = await SharedPreferences.getInstance();
    final key = _tempsSeriesColorsKey(deviceId);
    final clean = <String, String>{};
    for (final entry in colors.entries) {
      if (!_tempsColorKey(entry.key)) continue;
      final hex = entry.value.trim().toUpperCase();
      if (!tempsSeriesLookStoredOk(hex)) continue;
      clean[entry.key] = hex;
    }
    if (clean.isEmpty) {
      await p.remove(key);
      return;
    }
    await p.setString(key, jsonEncode(clean));
  }

  static Future<List<String>> loadAllTempsPaletteForDevice(String deviceId) async {
    final id = deviceId.trim();
    final p = await SharedPreferences.getInstance();
    if (id.isEmpty) return loadAllTempsPalette();
    final per = p.getStringList(_allTempsPaletteDeviceKey(id));
    if (per != null && per.isNotEmpty) return per;
    return loadAllTempsPalette();
  }

  static String _allTempsKnownCloudDeviceKey(String deviceId) =>
      '$_keyAllTempsKnownCloud:${deviceId.trim()}';

  /// Cloud probes this phone has already offered on Temps for one controller.
  /// A key in this list stays off the graph until the user checks it again.
  static Future<void> saveAllTempsKnownCloudForDevice(
    String deviceId,
    Set<String> ids,
  ) async {
    final id = deviceId.trim();
    final p = await SharedPreferences.getInstance();
    final key =
        id.isEmpty ? _keyAllTempsKnownCloud : _allTempsKnownCloudDeviceKey(id);
    final list = ids.toList()..sort();
    if (list.isEmpty) {
      await p.remove(key);
      return;
    }
    await p.setStringList(key, list);
  }

  static Future<List<String>> loadAllTempsKnownCloudForDevice(
    String deviceId,
  ) async {
    final id = deviceId.trim();
    final p = await SharedPreferences.getInstance();
    if (id.isEmpty) {
      return p.getStringList(_keyAllTempsKnownCloud) ?? const [];
    }
    return p.getStringList(_allTempsKnownCloudDeviceKey(id)) ?? const [];
  }


  static String _tempsAlertKey(String deviceId) {
    final id = deviceId.trim();
    if (id.isEmpty) return 'cst1pot_temps_alert_f';
    return 'cst1pot_temps_alert_f:$id';
  }

  /// Alert temperatures in Fahrenheit, keyed like the Temps series colors.
  /// A bare number is an alert that is on. `{f, on}` keeps a temperature
  /// while the pill switch is off.
  static Future<Map<String, TempsSeriesAlert>> loadTempsAlerts(
    String deviceId,
  ) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_tempsAlertKey(deviceId));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, TempsSeriesAlert>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        if (key is! String || key.isEmpty || key.length > 80) continue;
        final alert = _tempsAlertFromStored(entry.value);
        if (alert != null) out[key] = alert;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  static TempsSeriesAlert? _tempsAlertFromStored(Object? value) {
    if (value is num) {
      final f = value.toDouble();
      if (!f.isFinite || f < 0 || f > 600) return null;
      return TempsSeriesAlert(fahrenheit: f);
    }
    if (value is Map) {
      final rawF = value['f'];
      final f = rawF is num ? rawF.toDouble() : double.tryParse('$rawF');
      if (f == null || !f.isFinite || f < 0 || f > 600) return null;
      return TempsSeriesAlert(fahrenheit: f, on: value['on'] != false);
    }
    return null;
  }

  static Future<void> saveTempsAlerts(
    String deviceId,
    Map<String, TempsSeriesAlert> alerts,
  ) async {
    final p = await SharedPreferences.getInstance();
    final key = _tempsAlertKey(deviceId);
    final clean = <String, Map<String, Object>>{};
    for (final entry in alerts.entries) {
      if (entry.key.isEmpty || entry.key.length > 80) continue;
      final f = entry.value.fahrenheit;
      if (!f.isFinite || f < 0 || f > 600) continue;
      clean[entry.key] = {'f': f, 'on': entry.value.on};
    }
    if (clean.isEmpty) {
      await p.remove(key);
      return;
    }
    await p.setString(key, jsonEncode(clean));
  }

  static String _tempsGraphKey(String deviceId) =>
      '$_keyTempsGraphSourcePrefix${deviceId.trim()}';

  static String _fwAlertSkippedKey(String deviceId) =>
      'cst1pot_fw_alert_skip:${deviceId.trim()}';

  static Future<String?> loadFwAlertSkippedVersion(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_fwAlertSkippedKey(id));
    if (s == null || s.trim().isEmpty) return null;
    return s.trim();
  }

  static Future<void> saveFwAlertSkippedVersion(
    String deviceId,
    String version,
  ) async {
    final id = deviceId.trim();
    final ver = version.trim();
    if (id.isEmpty || ver.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_fwAlertSkippedKey(id), ver);
  }

  static Future<void> saveTempsGraphSourceForDevice(
    String deviceId,
    String sourceId,
  ) async {
    final p = await SharedPreferences.getInstance();
    final v = sourceId.trim();
    if (v.isEmpty) {
      await p.remove(_tempsGraphKey(deviceId));
      return;
    }
    await p.setString(_tempsGraphKey(deviceId), v);
    await p.setString(_keyTempsGraphSource, v);
  }

  static Future<String?> loadTempsGraphSourceForActive() async {
    return loadTempsGraphSource();
  }

  static Future<String?> loadTempsGraphSourceForDevice(String deviceId) async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_tempsGraphKey(deviceId));
    if (s == null || s.trim().isEmpty) return null;
    return s.trim();
  }

  /// Drop phone-side prefs for one controller (multi-controller remove).
  static Future<void> clearPerDeviceControllerPrefs(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await clearVerifiedLanIpForDevice(id);
    await clearLastLanIpForDevice(id);
    await clearLocalMqttCreds(id);
    await SecurePrefs.deleteCloudMqttCreds(id);
    await p.remove(_cloudNetKey(id));
    await p.remove(_grillPortalCredsKey(id));
    await p.remove(_tempsGraphKey(id));
    await p.remove(_fwAlertSkippedKey(id));
    await clearSmokerDisplayNameForDevice(id);
  }

  /// Factory reset on the active controller only; other profiles stay on phone.
  static Future<void> clearActiveControllerForReprovision() async {
    final p = await SharedPreferences.getInstance();
    final mqttId = p.getString(_keyMqttId)?.trim();
    if (mqttId != null && mqttId.isNotEmpty) {
      await SecurePrefs.deleteCloudMqttCreds(mqttId);
      await clearLocalMqttCreds(mqttId);
      await p.remove(_cloudNetKey(mqttId));
      await p.remove(_tempsGraphKey(mqttId));
    }
    await clearForReprovision();
  }

  /// Factory reset used to leave the network password on the phone, and setup
  /// wrote it back. Forget it once on the first launch after that fix.
  static Future<void> forgetWifiLeftByFactoryReset() async {
    final p = await SharedPreferences.getInstance();
    const done = 'cst1pot_forgot_wifi_after_factory_reset';
    if (p.getBool(done) == true) return;
    await p.remove(_keyLastWifiSsid);
    await p.remove(_keyLastWifiPass);
    await p.remove(_keyWifiBySsid);
    await p.setBool(done, true);
  }

  static Future<void> clearForReprovision() async {
    final p = await SharedPreferences.getInstance();
    await markMandatoryBleSetup();
    await clearDemoWithoutGrill();
    await p.remove(_keySetupDone);
    await _clearLanHostPrefs(p);
    await p.remove(_keySmokerDisplayName);
    await p.remove(_keyLastLanIp);
    await p.remove(_keyManualLanIp);
    await p.remove(_keyTailnetHost);
    await p.remove(_keyPhoneTailscaleAuthKey);
    await p.remove(_keyPhoneNodeHost);
    await p.remove(_keyWifiEverConnected);
    await p.remove(_keyLastWifiSsid);
    await p.remove(_keyLastWifiPass);
    await p.remove(_keyWifiBySsid);
    await p.remove(_keyUserChoseCelsius);
    await clearOnboardingStep();
    await p.remove(_keyOnboardingPermissionsPrimer);
  }
}

class PortalSignInAttempt {
  const PortalSignInAttempt({
    required this.at,
    required this.success,
    required this.message,
  });

  final DateTime at;
  final bool success;
  final String message;
}
