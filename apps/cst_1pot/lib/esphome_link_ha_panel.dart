import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:meta/meta.dart';

import 'command_path_prompt.dart';
import 'controller_command_gate.dart';
import 'link_capabilities.dart';
import 'demo/demo_cook.dart';
import 'demo/panel_demo_prefs.dart';
import 'app_version.dart';
import 'firmware_catalog.dart';
import 'grill_live_merge.dart';
import 'pending_hold.dart';
import 'grill_live_status.dart';
import 'ble/ble_provision_client.dart';
import 'ha/ha_grill_list_row.dart';
import 'ha/ha_temp_history.dart';
import 'ha/ha_demo_publish_guard.dart';
import 'ha/ha_grill_transport.dart';
import 'ha/ha_alerts_settings_api.dart';
import 'ha/ha_integration_about.dart';
import 'ha/ha_portal_bridge.dart';
import 'ha/ha_recipes_api.dart';
import 'ha/ha_recipes_readonly.dart';
import 'ha/ha_websocket_client.dart';
import 'portal_api.dart';
import 'controller_registry.dart';
import 'models/device_state.dart';
import 'chamber_rtd_cal.dart';
import 'cook_live_ack.dart';
import 'lan_host.dart';
import 'network_display.dart';
import 'smoker_ack.dart';
import 'models/esphome_entities.dart';
import 'phone_link_policy.dart';
import 'portal_smoker_push.dart';

/// Cook [EsphomeLink] for the Home Assistant sidebar web panel.
class EsphomeLink {
  EsphomeLink({@visibleForTesting HaWebsocketClient? ws})
      : _ws = ws ?? HaWebsocketClient() {
    unawaited(_loadPrefs());
  }

  final ValueNotifier<DeviceState> state = ValueNotifier(DeviceState.empty);
  final ValueNotifier<UpdateCheck> updateCheck = ValueNotifier(UpdateCheck.empty);
  final ValueNotifier<GrillFirmwareAlert?> grillFirmwareAlert =
      ValueNotifier(null);
  final ValueNotifier<int> grillFirmwareUpdateUiSignal = ValueNotifier(0);
  final ValueNotifier<bool> firmwareScreenOpen = ValueNotifier(false);
  final ValueNotifier<bool> firmwareUpdateActive = ValueNotifier(false);
  final ValueNotifier<String> updateNotice = ValueNotifier('');
  final ValueNotifier<int> mqttStatsTick = ValueNotifier(0);
  final ValueNotifier<int> controllerSwitchTick = ValueNotifier(0);
  final ValueNotifier<int> tempsLookTick = ValueNotifier(0);
  bool tempsLookFromController = false;
  List<String> probeNamesLive = const ['', '', '', ''];
  List<String> tempsColorsLive = const ['', '', '', '', '', '', ''];
  List<String> tempsBarsLive = const ['', '', '', ''];
  /// Per-probe Alert-at on/off the controller reports (P1 to P4).
  List<bool> tempsAlertsLive = const [false, false, false, false];
  var tempsAlertFromController = false;

  /// Portal All Temps through HA, plus the coordinator history buffer.
  ///
  /// The phone backfills graphs from the portal. The HA panel does the same
  /// when the portal session is signed in, and always merges temperatures the
  /// integration has already seen so a reload is not a blank chart.
  Future<Map<String, dynamic>?> fetchAllTemps({bool refresh = false}) async {
    final entryId = _entryId;
    if (entryId == null || entryId.isEmpty) return null;
    Map<String, dynamic>? portal;
    try {
      final resp = await _ws.sendCommand(
        'chain_smoker/all_temps',
        extra: <String, dynamic>{
          'entry_id': entryId,
          if (refresh) 'refresh': true,
        },
      );
      final result = resp['result'];
      if (result is Map && result['payload'] is Map) {
        portal = Map<String, dynamic>.from(result['payload'] as Map);
      }
    } catch (_) {}
    Map<String, dynamic>? history;
    try {
      final resp = await _ws.sendCommand(
        'chain_smoker/temp_history',
        extra: <String, dynamic>{'entry_id': entryId},
      );
      final result = resp['result'];
      if (result is Map && result['payload'] is Map) {
        history = Map<String, dynamic>.from(result['payload'] as Map);
      }
    } catch (_) {}
    return mergeHaTempHistory(portal: portal, history: history);
  }

  /// HA panel portal sign-in lives on the integration options, not Settings.
  Future<bool> portalSignedIn() async {
    try {
      if (!_ws.isOpen) await _ws.connect();
      final resp = await _ws.sendCommand('chain_smoker/portal_status');
      final result = resp['result'];
      return result is Map && result['has_session'] == true;
    } catch (_) {
      return false;
    }
  }
  final ValueNotifier<CommandPathSettings> commandPath =
      ValueNotifier(const CommandPathSettings());
  final ValueNotifier<CommandPathPrompt?> pathPrompt = ValueNotifier(null);

  final BleProvisionClient ble = BleProvisionClient.cook;

  bool get viewOnly => false;

  /// Home Assistant has no cloud view. Commands follow the entry's link.
  bool get controlLocked => false;
  LinkCapabilities get capabilities => LinkCapabilities.haEmbed;
  bool get isEmbedded => true;
  String get grillStorageId => _entryId ?? '';

  final HaWebsocketClient _ws;
  late final HaGrillTransport _transport = HaGrillTransport(_ws);
  late final HaPortalBridge _portalBridge = HaPortalBridge(_ws);

  String? _entryId;
  String? _registryDeviceId;
  StreamSubscription<Map<String, dynamic>>? _liveSub;
  var _disposed = false;
  DemoCook? _boundDemo;
  var _demoPaused = false;
  var _ignoreLive = false;
  Map<String, dynamic>? _demoLiveOverride;
  Future<void> _tempsLookChain = Future.value();

  final HaDemoPublishGuard _demoPublishGuard = HaDemoPublishGuard();

  /// Settings the user just changed, held until the controller echoes them.
  final PendingHold _pending = PendingHold();

  @visibleForTesting
  int get haPanelTransportPublishCmdCalls =>
      _demoPublishGuard.transportPublishCalls;

  @visibleForTesting
  HaDemoPublishGuard get demoPublishGuard => _demoPublishGuard;

  String? get haEntryId => _entryId;

  HaAlertsSettingsApi get alertsSettings => HaAlertsSettingsApi(_ws);

  bool get demoPaused => _demoPaused;

  Map<String, dynamic>? get latestLive =>
      _demoPaused ? _demoLiveOverride : _transport.latestLive;

  void bindDemoCook(DemoCook demo) {
    _boundDemo?.removeListener(_onBoundDemo);
    _boundDemo = demo;
    demo.addListener(_onBoundDemo);
  }

  void _onBoundDemo() {
    if (!_demoPaused || _boundDemo == null) return;
    final d = _boundDemo!;
    state.value = d.state.copyWith(
      connected: true,
      grillDataLive: true,
      linkLabel: 'Demo',
      activePath: 'ha',
    );
    _demoLiveOverride = d.tuningLivePayload;
    mqttStatsTick.value++;
  }

  bool get cookPathLive =>
      _transport.isConnected && state.value.grillDataLive;
  bool get commandTargetVerified => _entryId != null;
  bool get grillCookSynced => cookPathLive;
  bool get mqttSessionUp => _transport.isConnected;
  bool get lanCookPathLive => cookPathLive;
  bool get bleLinkUp => false;
  bool get splitLanLive => false;
  bool get grillMqttLive => cookPathLive;
  bool get controllerIdentityMismatch => false;
  bool get homeLanTelemetryReady => state.value.grillDataLive;
  bool get mqttNeedsBleRepair => false;
  bool get mqttAuthBackoffActive => false;
  String get mqttBrokerLabel => 'Home Assistant';
  String get connectionBannerMessage => '';

  String? get lastConnectFailureDetail => _ws.lastConnectFailureDetail;

  String get liveMqttDeviceId =>
      state.value.lanHostname.trim().isNotEmpty
          ? state.value.lanHostname
          : (_entryId ?? '');

  String get liveSmokerDisplayName => state.value.smokerDisplayName;

  String get host => '';
  int get port => 80;
  String get connectedIpv4 => '';
  String get baseUrl => '';

  int mqttSessionDrops = 0;
  int mqttReconnects = 0;
  String mqttLastNote = 'Home Assistant';

  String wifiDetailHostLabel(DeviceState s) {
    final host = s.lanHostname.trim();
    return host.isNotEmpty ? host : 'HA cook link';
  }

  String wifiSummaryLabel(DeviceState s) => NetworkDisplay.wifiSummary(
        wifiSsid: s.wifiSsid,
        grillWifiStaUp: s.grillWifiStaUp,
        mqttLive: grillMqttLive,
        connected: s.connected,
        wifiIp: s.wifiIp.trim().isNotEmpty ? s.wifiIp : connectedIpv4,
      );

  String smokerHostSummary(DeviceState s) => NetworkDisplay.smokerHost(
        lanHostname: s.lanHostname,
        savedLanHost: s.lanHostname,
        connectedIpv4: connectedIpv4,
        linkHost: host,
      );

  String get homeStatusText {
    final s0 = state.value;
    final terminal = firmwareNoteIsTerminal(s0.fwUpdateNote);
    final step = firmwareStepActive(
      fwProgress: s0.fwProgress,
      fwUpdateNote: s0.fwUpdateNote,
    );
    final starting =
        firmwareUpdateActive.value && !terminal && s0.fwProgress < 0;
    if (step || starting) return '';
    if (!_transport.isConnected) return 'Connecting…';
    final live = _transport.latestLive ?? const <String, dynamic>{};
    final msg = GrillLiveStatus.phoneStatusFromLive(
      s0.statusMsg,
      live: live,
      previous: s0.statusMsg,
    );
    if (msg.isNotEmpty) return msg;
    return s0.grillDataLive ? 'Ready' : 'Connecting…';
  }

  Future<void> _loadPrefs() async {}

  Future<void> restoreConfiguredHost() async {}

  Future<List<HaGrillListRow>> listGrills() async {
    await _ws.connect();
    final listResp = await _ws.sendCommand('chain_smoker/list_grills');
    final result = listResp['result'];
    final raw = (result is Map ? result['grills'] as List? : null) ?? [];
    // Older backends omit can_remove; only an explicit false hides delete.
    final listCanRemove = !(result is Map && result['can_remove'] == false);
    return [
      for (final row in raw)
        if (row is Map)
          HaGrillListRow(
            entryId: row['entry_id']?.toString() ?? '',
            deviceId: row['device_id']?.toString().trim() ?? '',
            displayName: row['display_name']?.toString() ??
                row['title']?.toString() ??
                'Controller',
            connected: row['connected'] == true,
            loaded: row['loaded'] != false,
            canRemove: listCanRemove && row['can_remove'] != false,
          ),
    ].where((g) => g.entryId.isNotEmpty).toList();
  }

  Future<void> removeGrill(String entryId) async {
    await _ws.connect();
    await _ws.sendCommand(
      'chain_smoker/remove_grill',
      extra: <String, dynamic>{'entry_id': entryId},
    );
  }

  Future<void> startHaPanel({required String entryId}) async {
    PortalApi.haBridge = _portalBridge;
    if (_disposed) return;
    if (!_ws.isOpen) await _ws.connect();
    clearCookStateForControllerSwitch();
    _entryId = entryId;
    await _transport.selectEntry(entryId);
    await _liveSub?.cancel();
    _liveSub = _transport.liveStream.listen(_onLive);
    state.value = state.value.copyWith(
      connected: true,
      grillDataLive: false,
      linkLabel: 'Home Assistant',
      activePath: 'ha',
      lanHostname: entryId,
    );
  }

  /// Probe names and colors the controller stores (same as the phone link).
  void _noteTempsLook(Map<String, dynamic> j) {
    final names = liveStringListFromLive(j, 'probe_names', 4);
    final colors = liveStringListFromLive(j, 'temps_colors', 7);
    if (names == null || colors == null) return;
    final bars =
        liveStringListFromLive(j, 'temps_bars', 4) ?? const ['', '', '', ''];
    bool same(List<String> a, List<String> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    if (tempsLookFromController &&
        same(probeNamesLive, names) &&
        same(tempsColorsLive, colors) &&
        same(tempsBarsLive, bars)) {
      return;
    }
    probeNamesLive = names;
    tempsColorsLive = colors;
    tempsBarsLive = bars;
    tempsLookFromController = true;
    tempsLookTick.value++;
  }

  /// Alert-at on/off per probe, as the controller stores it (read-only).
  void _noteTempsAlerts(Map<String, dynamic> j) {
    if (j.containsKey('temps_alert_f')) tempsAlertFromController = true;
    final raw = j['temps_alerts'];
    if (raw is! List) return;
    final next = <bool>[
      for (var i = 0; i < 4; i++)
        i < raw.length && (raw[i] == true || (raw[i] is num && raw[i] != 0)),
    ];
    var same = true;
    for (var i = 0; i < 4; i++) {
      if (tempsAlertsLive[i] != next[i]) same = false;
    }
    if (same) return;
    tempsAlertsLive = next;
    tempsLookTick.value++;
  }

  void _onLive(Map<String, dynamic> rawLive) {
    if (_disposed || _ignoreLive) return;
    final j = _pending.overlay(rawLive);
    final cur = state.value;
    double? numOf(String key) {
      final v = j[key];
      return v is num ? v.toDouble() : null;
    }
    final chamber = numOf('chamber_f');
    final firepot = numOf('firepot_f');
    final rawStatus = j['status_msg'] is String
        ? j['status_msg'] as String
        : (j['status'] is String ? j['status'] as String : cur.statusMsg);
    final deviceId = j['device_id']?.toString().trim() ?? '';
    if (deviceId.isNotEmpty &&
        LanHost.looksLikeUnitHost(deviceId) &&
        deviceId != _registryDeviceId) {
      _registryDeviceId = deviceId;
      unawaited(ControllerRegistry.instance.setActive(deviceId));
    }
    final hasTelemetry = j.isNotEmpty &&
        (j.containsKey('go') ||
            j.containsKey('chamber_f') ||
            j.containsKey('cook_mode') ||
            j.containsKey('device_id') ||
            j['kind']?.toString() == 'live');
    _noteTempsLook(j);
    _noteTempsAlerts(j);
    var next = applyProbesFromLive(applyRecipeFromLive(
      applyFirmwareFromLive(
      applyWifiFromLive(
      cur.copyWith(
      connected: _transport.isConnected,
      grillDataLive: hasTelemetry,
      linkLabel: 'Home Assistant',
      activePath: 'ha',
      lanHostname: deviceId.isNotEmpty
          ? deviceId
          : (cur.lanHostname.isNotEmpty ? cur.lanHostname : (_entryId ?? '')),
      go: j['go'] is bool ? j['go'] as bool : cur.go,
      cookMode:
          j['cook_mode'] is String ? j['cook_mode'] as String : cur.cookMode,
      pLevel: j['p_level'] is String ? j['p_level'] as String : cur.pLevel,
      setpointF: numOf('setpoint_f') ?? cur.setpointF,
      chamberF: chamber != null && chamber > 0 && chamber < 1200
          ? chamber
          : cur.chamberF,
      applyFirepotF: j.containsKey('firepot_f'),
      firepotF: j.containsKey('firepot_f')
          ? (GrillLiveStatus.firepotHasActualReading(firepot) ? firepot : null)
          : cur.firepotF,
      statusMsg: GrillLiveStatus.phoneStatusFromLive(
        rawStatus,
        live: j,
        previous: cur.statusMsg,
      ),
      augerOn: j['auger_on'] is bool ? j['auger_on'] as bool : cur.augerOn,
      hotrodOn: j['hotrod_on'] is bool ? j['hotrod_on'] as bool : cur.hotrodOn,
      fanOn: j['fan_on'] is bool ? j['fan_on'] as bool : cur.fanOn,
      primeActive:
          j['prime_active'] is bool ? j['prime_active'] as bool : cur.primeActive,
      cookRunS: j['cook_run_s'] is num ? (j['cook_run_s'] as num).round() : cur.cookRunS,
      totalRunS: j['total_run_s'] is num ? (j['total_run_s'] as num).round() : cur.totalRunS,
      smokerDisplayName: j['smoker_display_name'] is String
          ? j['smoker_display_name'] as String
          : cur.smokerDisplayName,
      firmwareVersion: j['firmware_version'] is String
          ? j['firmware_version'] as String
          : (j['fw_s3'] is String ? j['fw_s3'] as String : cur.firmwareVersion),
      settingsApiAvailable: true,
    ),
      j,
    ),
      j,
    ),
      j,
    ), j);
    next = applySettingsFromLive(next, j);
    state.value = next;
    if (j.containsKey('fw_update_active')) {
      final raw = j['fw_update_active'];
      firmwareUpdateActive.value =
          raw == true || raw == 1 || raw == 'true' || raw == '1';
    }
    mqttStatsTick.value++;
  }

  Future<void> _publishCmd(Map<String, dynamic> fields) async {
    final held = <String, dynamic>{
      for (final e in fields.entries)
        if (kHeldSettingKeys.contains(e.key)) e.key: e.value,
    };
    await _demoPublishGuard.publish(
      fields: fields,
      simulate: (f) async {
        _boundDemo?.applyDemoLinkFields(f);
        _onBoundDemo();
      },
      transport: (f) async {
        // Show the change now and keep it until the controller echoes it, so
        // the next live frame (about 1 s) cannot flip it back.
        if (held.isNotEmpty) {
          _pending.holdAll(held);
          state.value = applySettingsFromLive(state.value, held);
        }
        try {
          await _transport.publishCmd(f);
        } catch (_) {
          // Not sent: stop holding and show what the controller reports.
          _pending.releaseAll(held.keys);
          final live = _transport.latestLive;
          if (live != null) _onLive(live);
          rethrow;
        }
      },
    );
  }

  Future<void> haPublishCmd(Map<String, dynamic> fields) async =>
      _publishCmd(fields);

  Future<HaIntegrationAbout> fetchIntegrationAbout({bool refresh = false}) async {
    if (!_ws.isOpen) await _ws.connect();
    final resp = await _ws.sendCommand(
      'chain_smoker/integration_about',
      extra: <String, dynamic>{
        if (refresh) 'refresh': true,
      },
    );
    final result = resp['result'];
    if (result is Map<String, dynamic>) {
      return HaIntegrationAbout.fromJson(result);
    }
    if (result is Map) {
      return HaIntegrationAbout.fromJson(Map<String, dynamic>.from(result));
    }
    return HaIntegrationAbout.empty;
  }

  Future<PortalRecipeList> fetchHaRecipes() async {
    if (_demoPaused) return DemoCook.recipes;
    final api = HaRecipesApi(_ws);
    return loadHaRecipesReadOnly(fetchList: api.fetchRecipeList);
  }

  Future<void> deployHaRecipe(String recipeId) async {
    if (_demoPaused) return;
    final entry = _entryId;
    if (entry == null) throw StateError('No controller selected');
    await HaRecipesApi(_ws).deployRecipe(entryId: entry, recipeId: recipeId);
  }

  Future<void> powerOff() async =>
      _publishCmd(const {'go': false, 'cook_mode': 'Off'});

  Future<void> engageCookMode(String mode) async {
    if (mode != 'Heat' && mode != 'Smoke') return;
    await _publishCmd({'cook_mode': mode, 'go': true});
  }

  Future<void> setCookMode(String mode) async =>
      _publishCmd({'cook_mode': mode});

  Future<void> setSetpoint(double value) async {
    var next = (value / 5).round() * 5.0;
    next = next.clamp(140, 450).toDouble();
    await _publishCmd({'setpoint_f': next});
  }

  Future<void> setPLevel(String level) async {
    if (!Cs1PotEntities.pLevels.contains(level)) return;
    await _publishCmd({'p_level': level});
  }

  Future<void> toggleManualFan() async =>
      _publishCmd({'fan_on': !state.value.fanOn});

  /// Same cst/cmd fields the phone sends: `manual_auger`, or a prime cancel
  /// while the controller is priming.
  Future<void> toggleManualAuger() async {
    if (state.value.primeActive) {
      await cancelPrime();
      return;
    }
    await _publishCmd({'manual_auger': !state.value.augerOn});
  }

  Future<void> toggleManualHotrod() async =>
      _publishCmd({'manual_hotrod': !state.value.hotrodOn});

  Future<void> connectManualIpv4(String ip) async {}
  Future<void> rediscoverControllerAddress() async {}
  Future<void> ensureConnected() async {
    if (!_ws.isOpen) await _ws.connect();
    if (_entryId != null) await _transport.selectEntry(_entryId!);
  }

  Future<bool> ensureBleConnectedToGrill() async => false;
  /// Portal catalog via the HA integration (avoids browser CORS). Never
  /// publishes cst/cmd. Falls back to the grill's last `fw_cat_*` values.
  Future<void> checkCloudVersions({bool refreshPortal = false}) async {
    const defaultHw = '0.0.1b';
    final s0 = state.value;
    final hwRaw = s0.hwRevision.trim();
    final portalHw =
        RegExp(r'^\d+\.\d+\.\d+(?:[a-z]|beta_\d+)?$').hasMatch(hwRaw);
    final hw = portalHw ? hwRaw : defaultHw;
    Map<String, dynamic>? fromGrill;
    if (s0.fwCatOk &&
        (s0.fwCatCore.isNotEmpty || s0.fwCatComms.isNotEmpty)) {
      fromGrill = <String, dynamic>{
        if (s0.fwCatCore.isNotEmpty)
          'core': <String, dynamic>{'version': s0.fwCatCore},
        if (s0.fwCatComms.isNotEmpty)
          'comms': <String, dynamic>{'version': s0.fwCatComms},
        'hw_version': hw,
      };
    }
    if (fromGrill != null) {
      updateCheck.value = updateCheckFrom(
        installedApp: AppVersion.name,
        installedBuild: AppVersion.build,
        installedGrill: s0.firmwareVersion.trim(),
        installedComms: s0.commsFw.trim(),
        hwRevision: hw,
        grillLatest: fromGrill,
        platform: 'web',
      );
    }
    Map<String, dynamic>? catalog;
    try {
      final resp = await _ws.sendCommand(
        'chain_smoker/firmware_latest',
        extra: <String, dynamic>{
          'hw_revision': hw,
          if (refreshPortal) 'cache_bust': true,
          if (_entryId != null && _entryId!.isNotEmpty) 'entry_id': _entryId,
        },
      );
      final result = resp['result'];
      if (result is Map && result['catalog'] is Map) {
        catalog = Map<String, dynamic>.from(result['catalog'] as Map);
      }
    } catch (_) {
      catalog = null;
    }
    final s = state.value;
    Map<String, dynamic>? latest = catalog ?? fromGrill;
    if (s.fwCatOk &&
        (s.fwCatCore.isNotEmpty || s.fwCatComms.isNotEmpty)) {
      latest = <String, dynamic>{
        ...?catalog,
        if (s.fwCatCore.isNotEmpty)
          'core': <String, dynamic>{'version': s.fwCatCore},
        if (s.fwCatComms.isNotEmpty)
          'comms': <String, dynamic>{'version': s.fwCatComms},
        'hw_version': hw,
      };
    }
    updateCheck.value = updateCheckFrom(
      installedApp: AppVersion.name,
      installedBuild: AppVersion.build,
      installedGrill: s.firmwareVersion.trim(),
      installedComms: s.commsFw.trim(),
      hwRevision: hw,
      grillLatest: latest,
      platform: 'web',
    );
  }
  void schedulePortalVersionCheckIfReady({bool force = false}) {}
  Future<String?> completeGrillFirmwareAlert({required bool startUpdate}) async {
    if (!startUpdate) return null;
    return startGrillFirmwareUpdate();
  }

  Future<String?> startGrillFirmwareUpdate({String target = 'both'}) async {
    final which =
        target == 'comms' ? 'comms' : target == 'core' ? 'core' : 'both';
    try {
      await _publishCmd({'fw_update': true, 'fw_target': which});
      firmwareUpdateActive.value = true;
      grillFirmwareUpdateUiSignal.value++;
      return null;
    } catch (e) {
      return e.toString();
    }
  }
  Future<String?> applyControllerDisplayName(String name) async {
    await _publishCmd({'smoker_name': name.trim()});
    return null;
  }

  Future<String?> waitForPortalRenameSync(String name) async => null;
  Future<void> pushGrillPortalCloudCreds(
    Map<String, dynamic> creds, {
    PortalPushOptions options = PortalSmokerPush.resendPush,
  }) async {}
  Future<bool> attemptGrillFactoryReset() async => false;
  Future<void> clearPhoneSetupForReprovision() async {}
  Future<void> applyUnitsDisplayPreference(bool fahrenheit) async {
    await _publishCmd({'units_f': fahrenheit});
  }

  Future<void> applyHomeAssistantBaseUrlToGrill(
    String raw, {
    int? lanWsPort,
  }) async {}

  Future<String> refreshCloudNow() async => 'Cloud cooks use the phone app.';
  Future<void> refreshPortalLinkFlags() async {}
  Future<void> refreshGrillCloudLinkState() async {}
  Future<void> refreshSmokerNetworkInfo({bool force = false}) async {}
  Future<void> refreshPhoneTunnelLiveStatus() async {}
  Future<void> refreshEmailVerifiedFromPortal() async {}
  Future<void> ensureHomeControllerLive() async {}
  Future<void> reconcileGrillTrustIfBleConnected() async {}
  Future<void> applyActiveControllerFromPrefs() async {}
  Future<void> setRemoteVpnCommands(bool on) async {}
  void cancelConnectRetry() {}
  void stopBackgroundReconnect() {}
  void startBackgroundReconnect() {}
  void warmPhoneTunnel() {}
  void resetMqttStats() {}

  Future<void> clearLiveTempsUntilValid() async {}

  bool get cookOnForReset => state.value.go;

  Future<void> setBacklightSleepMin(int minutes) async {
    final v = minutes.clamp(5, 240).toInt();
    state.value = state.value.copyWith(backlightSleepMin: v);
    await _publishCmd({'backlight_sleep_min': v});
  }

  Future<void> adjustBacklightSleep(int direction) async {
    await setBacklightSleepMin(state.value.backlightSleepMin + direction * 5);
  }

  Future<void> setTimeZone(String id) async {
    state.value = state.value.copyWith(tzId: id);
    final now = DateTime.now();
    await _publishCmd({
      'time_unix': now.toUtc().millisecondsSinceEpoch ~/ 1000,
      'tz_off_min': now.timeZoneOffset.inMinutes,
      'tz_id': id,
    });
  }

  Future<void> setCookDiag(bool on) async {}

  Future<void> setResumePowerLoss(bool on) async {
    final previous = state.value.resumePowerLoss;
    state.value = state.value.copyWith(resumePowerLoss: on);
    try {
      await _publishCmd({'resume_power_loss': on});
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(resumePowerLoss: previous);
      }
      rethrow;
    }
  }

  Future<void> setResumeMaxS(int seconds) async {
    final v = ((seconds / 30).round() * 30).clamp(30, 1800);
    final previous = state.value.resumeMaxS;
    state.value = state.value.copyWith(resumeMaxS: v);
    try {
      await _publishCmd({'resume_max_s': v});
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(resumeMaxS: previous);
      }
      rethrow;
    }
  }

  Future<void> adjustResumeMaxS(int direction) async {
    await setResumeMaxS(state.value.resumeMaxS + direction * 30);
  }

  Future<void> setDoorMode(bool on) async {
    await _publishCmd({'door_mode': on});
  }

  Future<void> loadRecipe(String recipeId) async {
    final live = _transport.latestLive;
    if ((live == null || live.isEmpty) && !state.value.grillDataLive) {
      throw Exception(
        'No live cook data from the controller yet. '
        'Wait until Home Assistant shows the grill connected, then try Load again.',
      );
    }
    state.value = state.value.copyWith(recipeLoadErr: '', recipeLoadErrId: '');
    await _publishCmd({'recipe_load': recipeId});
  }

  Future<void> startWaitingRecipe() async =>
      _publishCmd({'recipe_start': true});

  Future<void> cancelWaitingRecipe() async =>
      _publishCmd({'recipe_cancel': true});

  Future<void> suspendRecipe() async =>
      _publishCmd({'recipe_suspend': true});

  Future<void> resumeRecipe() async => _publishCmd({'recipe_resume': true});

  Future<void> skipRecipe() async {
    final next = state.value.recipeStep + 1;
    await _publishCmd({'recipe_skip': true, 'recipe_ack_step': next});
  }

  Future<void> ackRecipe() async => _publishCmd({'recipe_ack': true});

  Future<void> continueRecipe() async {
    final prev = state.value.recipeChoiceN;
    await _publishCmd({'recipe_continue': true, 'recipe_ack_choice_n': prev});
  }

  Future<void> markRecipeSkip(int step) async =>
      _publishCmd({'recipe_skip_at': step});

  Future<void> clearRecipeSkip(int step) async =>
      _publishCmd({'recipe_skip_clear': step});

  Future<void> _waitLiveAck(Map<String, dynamic> fields, String message) async {
    final snap = _transport.latestLive;
    if (snap != null && CookLiveAck.matchesCommandFields(fields, snap)) {
      return;
    }
    late final StreamSubscription<Map<String, dynamic>> sub;
    final done = Completer<void>();
    sub = _transport.liveStream.listen((live) {
      if (CookLiveAck.matchesCommandFields(fields, live) && !done.isCompleted) {
        done.complete();
      }
    });
    try {
      await done.future.timeout(
        SmokerAck.settleWindow,
        onTimeout: () => throw Exception(message),
      );
    } finally {
      await sub.cancel();
    }
  }

  Future<void> applyTempsLook({
    required String slot,
    String? name,
    String? colorHex,
    String? bars,
    bool? alertOn,
    double? alertF,
    bool reset = false,
  }) async {
    final fields = <String, dynamic>{'temps_slot': slot};
    if (reset) {
      fields['temps_reset'] = true;
    } else {
      if (colorHex != null && colorHex.isNotEmpty) {
        fields['temps_color'] = colorHex;
      }
      if (name != null) fields['temps_name'] = name;
      if (bars != null) fields['temps_bars'] = bars;
      if (alertOn != null) fields['temps_alert'] = alertOn;
      if (alertF != null) fields['temps_alert_f'] = alertF;
    }
    final previous = _tempsLookChain;
    final gate = Completer<void>();
    _tempsLookChain = gate.future;
    try {
      await previous;
      await _publishCmd(fields);
      await _waitLiveAck(fields, 'The controller did not take that color');
      tempsLookTick.value++;
    } finally {
      if (!gate.isCompleted) gate.complete();
    }
  }

  /// Switch the HA panel to another config entry (multi-controller homes).
  Future<void> switchHaPanelEntry(String entryId) async {
    await startHaPanel(entryId: entryId.trim());
  }
  void clearCookStateForControllerSwitch() {
    if (_disposed) return;
    _registryDeviceId = null;
    _demoLiveOverride = null;
    _transport.clearSnapshot();
    tempsLookFromController = false;
    probeNamesLive = const ['', '', '', ''];
    tempsColorsLive = const ['', '', '', '', '', '', ''];
    tempsBarsLive = const ['', '', '', ''];
    tempsAlertsLive = const [false, false, false, false];
    tempsLookTick.value++;
    state.value = ControllerCommandGate.clearedForSwitch(state.value);
    controllerSwitchTick.value++;
  }
  void resetGrillDisplayForLaunch() {}
  void setDemoPaused(bool paused) {
    _demoPaused = paused;
    _demoPublishGuard.demoPaused = paused;
    _ignoreLive = paused;
    if (paused) {
      _onBoundDemo();
    } else {
      _demoLiveOverride = null;
      final live = _transport.latestLive;
      if (live != null) {
        _onLive(live);
      }
    }
  }

  void setAppBackgroundRefreshActive(bool on) {}
  void syncClockOnAppOpen() {}
  Future<void> resetPanelScreen() async =>
      _publishCmd(const {'panel_reset': true});

  Future<void> setSendCookData(bool on) async {
    await _publishCmd({'mqtt_enable': on});
  }

  Future<void> setBrightnessPct(double value) async {
    final v = value.clamp(10, 100).toDouble();
    await _publishCmd({'brightness_pct': v});
  }

  Future<void> adjustBrightness(int direction) async {
    await setBrightnessPct(state.value.brightnessPct + direction * 10);
  }

  Future<void> setRelightF(double value) async {
    var v = (value / 10).roundToDouble() * 10;
    v = v.clamp(122, 932).toDouble();
    await _publishCmd({'relight_f': v});
  }

  Future<void> adjustRelightF(int direction) async {
    await setRelightF(state.value.relightF + direction * 10);
  }

  Future<void> setChamberCalOffsetF(double value) async {
    var v = value.roundToDouble().clamp(-40, 40).toDouble();
    await _publishCmd({'chamber_cal_offset_f': v});
  }

  Future<void> adjustChamberCalOffsetF(int direction) async {
    await setChamberCalOffsetF(state.value.chamberCalOffsetF + direction);
  }

  Future<void> setChamberCalUserDeltaF(double userDelta) async {
    await setChamberCalOffsetF(
      ChamberRtdCal.factoryZeroF + userDelta.roundToDouble(),
    );
  }

  Future<void> alignChamberCalToTargetF(double targetF) async {
    final chamber = state.value.chamberF;
    if (chamber == null) return;
    final delta = targetF - chamber;
    if (delta.abs() < 0.05) return;
    await setChamberCalOffsetF(state.value.chamberCalOffsetF + delta);
  }

  Future<void> setPelletWarnPct(double value) async {
    var v = (value / 5).roundToDouble() * 5;
    v = v.clamp(5, 50).toDouble();
    await _publishCmd({'pellet_warn_pct': v});
  }

  Future<void> adjustPelletWarn(int direction) async {
    await setPelletWarnPct(state.value.pelletWarnPct + direction * 5);
  }

  Future<void> setPelletCalEmptyMm(double value) async {
    await _publishCmd({'pellet_empty_mm': value});
  }

  Future<void> setPelletCalFullMm(double value) async {
    await _publishCmd({'pellet_full_mm': value});
  }

  Future<void> setPelletTofEnabled(bool enabled) async {
    await _publishCmd({'pellet_tof_enabled': enabled});
  }

  Future<void> setPelletCalLive(bool enabled) async {
    await _publishCmd({'pellet_cal_live': enabled});
  }

  Future<void> refreshPelletLiveReadings() async {}

  Future<void> setChildproofLock({required bool enabled, int? pin}) async {
    final fields = <String, dynamic>{'childproof_enabled': enabled};
    if (pin != null) fields['childproof_pin'] = pin.clamp(0, 9999);
    await _publishCmd(fields);
    state.value = state.value.copyWith(childproofLockEnabled: enabled);
  }

  void stageChildproofLock(bool enabled) {
    state.value = state.value.copyWith(childproofLockEnabled: enabled);
  }

  void abandonChildproofLockStage() {}

  Future<void> setChildproofIdleMin(int minutes) async {
    final v = minutes.clamp(1, 30);
    await _publishCmd({'childproof_idle_min': v});
    state.value = state.value.copyWith(childproofIdleMin: v);
  }

  Future<void> adjustChildproofIdleMin(int direction) async {
    await setChildproofIdleMin(state.value.childproofIdleMin + direction);
  }

  Future<void> setMeatProbe({
    required int index,
    bool? on,
    double? calF,
    int? profileId,
  }) async {
    final i = index.clamp(0, 3);
    final cmd = <String, dynamic>{'meat_probe': i + 1};
    if (on != null) cmd['meat_probe_on'] = on;
    if (calF != null) cmd['meat_probe_cal_f'] = calF.clamp(-50, 50);
    if (profileId != null) cmd['meat_probe_profile'] = profileId;
    await _publishCmd(cmd);
  }

  Future<void> setMeatProbeCurve({
    required int slot,
    required String name,
    required double a,
    required double b,
    required double c,
  }) async {
    await _publishCmd({
      'meat_probe_curve': slot.clamp(0, 3),
      'name': name,
      'a': a,
      'b': b,
      'c': c,
    });
  }

  Future<void> setMeatCalStep({
    required int probeIndex,
    required String step,
    double? tempF,
    int? slot,
  }) async {
    final cmd = <String, dynamic>{
      'meat_cal': step,
      'meat_probe': probeIndex.clamp(0, 3) + 1,
    };
    if (tempF != null) cmd['temp_f'] = tempF;
    if (slot != null) cmd['slot'] = slot.clamp(0, 1);
    await _publishCmd(cmd);
  }

  Future<void> setMeatCalName({required int slot, required String name}) async {
    await _publishCmd({
      'meat_cal_name': name,
      'slot': slot.clamp(0, 1),
    });
    final names = List<String>.from(state.value.meatCalNames);
    while (names.length < 2) {
      names.add(names.isEmpty ? 'Custom 1' : 'Custom 2');
    }
    names[slot.clamp(0, 1)] = name;
    state.value = state.value.copyWith(meatCalNames: names);
  }

  Future<void> setFirepotTc(bool on) async {
    if (on && !GrillLiveStatus.firepotHasActualReading(state.value.firepotF)) {
      return;
    }
    await _publishCmd({'firepot_tc': on});
  }

  Future<void> runBackgroundRefreshTick() async {}

  void noteEmailVerified(bool verified) {}

  Future<void> setUseBleForLocal(bool on) async {}

  Future<bool> enableBluetoothForWifiChange() async => false;

  Future<String?> sendCookDataEnableBlockReason() async => 'portal';

  Future<void> startPrime({int seconds = 90}) async {
    await _publishCmd({'prime_s': seconds});
  }

  Future<void> cancelPrime() async {
    await _publishCmd(const {'prime_active': false});
  }

  Future<void> dispose() async {
    _disposed = true;
    _boundDemo?.removeListener(_onBoundDemo);
    await _liveSub?.cancel();
    await _transport.close();
    await _ws.dispose();
  }
}
