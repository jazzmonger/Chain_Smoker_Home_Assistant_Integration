import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:http/http.dart' as http;

import 'app_setup_store.dart';
import 'app_version.dart';
import 'chamber_rtd_cal.dart';
import 'command_path_prompt.dart';
import 'controller_command_gate.dart';
import 'controller_catalog.dart';
import 'controller_lan_probe.dart';
import 'controller_registry.dart';
import 'cook_alert.dart';
import 'cook_alert_coordinator.dart';
import 'cook_cmd_summary.dart';
import 'phone_alerts.dart';
import 'firmware_catalog.dart';
import 'ha/ha_grill_list_row.dart';
import 'ha/ha_integration_about.dart';
import 'ble/ble_access.dart';
import 'ble/ble_cook_bridge.dart';
import 'ble/ble_provision_client.dart';
import 'notification_choices.dart';
import 'push_notify.dart';
import 'ble/cs1pot_ble_constants.dart';
import 'ble/grill_ble_trust.dart';
import 'grill_live_merge.dart';
import 'grill_live_status.dart';
import 'grill_mqtt.dart';
import 'grill_mqtt_config.dart';
import 'lan_host.dart';
import 'link_capabilities.dart';
import 'network_display.dart';
import 'onboarding_step.dart';
import 'portal_api.dart';
import 'portal_http_policy.dart';
import 'portal_mqtt_debug_client.dart';
import 'portal_smoker_push.dart';
import 'link_trace.dart';
import 'secure_prefs.dart';
import 'models/device_state.dart';
import 'pellet_level_hw.dart';
import 'models/esphome_entities.dart';
import 'models/live_probes.dart';
import 'phone_link_policy.dart';
import 'temps_series_look.dart';
import 'phone_tunnel.dart';
import 'phone_wifi_info.dart';
import 'smoker_ack.dart';
import 'tailnet_host.dart';
import 'tailscale_platform.dart';
import 'temp_units.dart';
/// LAN client for ESPHome `web_server` REST + `/events` SSE on the 1-pot board.
class EsphomeLink {
  bool get viewOnly => false;

  /// Cook and recipe commands are off: cloud view has no path to the controller.
  bool get controlLocked => state.value.cloudViewLive;
  LinkCapabilities get capabilities => LinkCapabilities.phone;
  bool get isEmbedded => false;
  Object? get alertsSettings => null;
  String? get haEntryId => null;
  Map<String, dynamic>? get latestLive => null;
  Future<void> haPublishCmd(Map<String, dynamic> fields) async {}
  Future<HaIntegrationAbout> fetchIntegrationAbout({bool refresh = false}) async =>
      HaIntegrationAbout.empty;

  Future<PortalRecipeList> fetchHaRecipes() async =>
      const PortalRecipeList.signedOut();

  Future<List<HaGrillListRow>> listGrills() async => const [];

  Future<void> startHaPanel({required String entryId}) async {}

  Future<void> removeGrill(String entryId) async {
    throw UnsupportedError(
      'removeGrill is only available on the Home Assistant panel',
    );
  }

  /// Portal Live names the header from the account. The phone ignores this.
  void notePortalDisplayName(String name) {}

  EsphomeLink({http.Client? client, http.Client? commandClient})
      : _client = client ?? http.Client(),
        _cmd = commandClient ?? http.Client() {
    unawaited(_loadPathPrefs());
    unawaited(_reloadSavedLanHost());
    unawaited(_refreshPhoneSetupLatch());
    unawaited(_loadUnitsDisplayPrefs());
  }

  Future<void> _loadUnitsDisplayPrefs() async {
    _userChoseCelsius = await AppSetupStore.loadUserChoseCelsius();
  }

  bool _phoneDisplayUnitsF({bool? grillUnitsFahrenheit}) {
    return TempUnits.phoneDisplayUnitsF(
      grillUnitsFahrenheit: grillUnitsFahrenheit,
      userChoseCelsius: _userChoseCelsius,
    );
  }

  void _maybePushFahrenheitToGrill(bool? grillReportsF) {
    if (_userChoseCelsius || _disposed) return;
    if (grillReportsF == true) return;
    final now = DateTime.now();
    if (_lastGrillUnitsFPushAt != null &&
        now.difference(_lastGrillUnitsFPushAt!) < const Duration(seconds: 45)) {
      return;
    }
    _lastGrillUnitsFPushAt = now;
    unawaited(_pushGrillUnitsFahrenheit());
  }

  Future<void> _pushGrillUnitsFahrenheit() async {
    try {
      await _ensureGrillMqtt(required: false);
      if (_grillMqtt?.isConnected == true) {
        await _publishGrillCmd(const {'units_f': true});
      }
    } catch (e) {
      LinkTrace.instance.mqtt('units_f push failed: $e');
    }
  }

  /// Onboarding only: push a phone name when the controller has none yet.
  /// After that, Settings Change is the only writer. A reconnect must not
  /// put the old phone name back on the controller.
  Future<void> _syncSmokerDisplayNameFromPhone() async {
    final onboarding = await AppSetupStore.loadOnboardingStep();
    if (onboarding == null ||
        onboarding.index < OnboardingStep.portalAccount.index) {
      return;
    }
    final live = state.value.smokerDisplayName.trim();
    if (live.isNotEmpty && !LanHost.isHardwareIdLabel(live)) return;
    final profile = ControllerRegistry.instance.activeProfile;
    final activeId = profile?.deviceId.trim() ?? '';
    if (!ControllerCommandGate.matches(activeId, liveMqttDeviceId)) return;
    final perDevice = activeId.isEmpty
        ? null
        : await AppSetupStore.loadSmokerDisplayNameForDevice(activeId);
    final name = (perDevice ?? profile?.displayName)?.trim() ?? '';
    if (name.isEmpty || _disposed) return;
    try {
      await _pushSmokerDisplayNameToGrill(name);
    } catch (e) {
      LinkTrace.instance.path('smoker name: $e');
    }
  }

  Future<void> _pushSmokerDisplayNameToGrill(String trimmed) async {
    _requireCommandTarget();
    if (_grillMqtt?.isConnected != true && !_ble.isConnected) {
      await _ensureGrillMqtt(required: false)
          .timeout(const Duration(seconds: 8), onTimeout: () {});
    }
    var pushed = false;
    if (_grillMqtt?.isConnected == true) {
      await _grillMqtt!.publishCmd({'smoker_name': trimmed});
      pushed = true;
    }
    if (!pushed &&
        commandPath.value.useBleForLocal &&
        _ble.isConnected) {
      await _ble.sendCfg('SMOKER_NAME', trimmed);
      pushed = true;
    }
    if (!pushed) {
      throw StateError(
        'Connect to the controller on Wi-Fi or Bluetooth first.',
      );
    }
  }

  /// Settings Change: Wi-Fi when the phone, the controller, and the link are
  /// up. Bluetooth when Use BLE for local is on and GATT is already up.
  Future<String?> applyControllerDisplayName(String name) async {
    if (_disposed) return 'Not available';
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Enter a name';
    if (trimmed.length > 32) {
      return 'Name is too long (32 characters max)';
    }
    final phoneWifi = await PhoneWifiInfo.hasLanWifiIpv4();
    final controllerWifi = state.value.grillWifiStaUp == true;
    final linkUp = _grillMqtt?.isConnected == true;
    final block = PhoneLinkPolicy.controllerRenameBlock(
      phoneOnWifi: phoneWifi,
      controllerOnWifi: controllerWifi,
      appControllerLinkUp: linkUp,
      useBleForLocal: commandPath.value.useBleForLocal,
      bleLinkUp: _ble.isConnected,
    );
    if (block != null) return block;
    final overBle = PhoneLinkPolicy.controllerRenameOverBle(
      phoneOnWifi: phoneWifi,
      controllerOnWifi: controllerWifi,
      appControllerLinkUp: linkUp,
      useBleForLocal: commandPath.value.useBleForLocal,
      bleLinkUp: _ble.isConnected,
    );
    if (overBle && trimmed.length < 4) {
      return 'Use at least 4 characters for a Bluetooth name change.';
    }
    try {
      if (overBle) {
        await _ble.sendCfg('SMOKER_NAME', trimmed);
        _adoptControllerDisplayName(trimmed);
      } else {
        _requireCommandTarget();
        await _grillMqtt!.publishCmd({'smoker_name': trimmed});
        final confirmed = await _waitForControllerDisplayName(trimmed);
        if (!confirmed) {
          return 'Controller did not confirm the name';
        }
      }
    } catch (e) {
      return e.toString();
    }
    return null;
  }

  /// After [applyControllerDisplayName] succeeds, poll the portal until the
  /// label matches or return an error string for the user.
  Future<String?> waitForPortalRenameSync(String name) async {
    if (_disposed || name.isEmpty) return null;
    // The signed-in phone writes the portal name itself. The controller only
    // publishes it while Send cook data is on, so that path alone loses names.
    final portalId = await _activePortalDeviceId();
    if (portalId != null && portalId.isNotEmpty) {
      try {
        if (await PortalApi().updateSmokerAlias(portalId, name)) {
          LinkTrace.instance.cloud('portal name set for $portalId');
          return null;
        }
      } catch (e) {
        LinkTrace.instance.cloud('portal name write failed: $e');
      }
    }
    if (!PhoneLinkPolicy.portalRenameConfirmsNow(
      phonePortalUp: state.value.portalCloudUp,
      controllerOnWifi: state.value.grillWifiStaUp == true,
    )) {
      return PhoneLinkPolicy.portalRenameLater;
    }
    final deviceId = await _activePortalDeviceId();
    if (deviceId == null || deviceId.isEmpty) {
      return 'Controller id unknown — reconnect on home Wi‑Fi and try again.';
    }
    final session = await SecurePrefs.readPortalSession();
    if (session == null || session.isEmpty) {
      return 'Sign in under Settings → Online portal so the cloud can show this name.';
    }
    await _kickPortalCloudAfterRename(name);
    return _waitForPortalDisplayName(deviceId, name);
  }

  Future<bool> _waitForControllerDisplayName(String name) async {
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    final want = name.trim();
    while (!_disposed && DateTime.now().isBefore(deadline)) {
      final live = _grillMqtt?.live;
      final got = live == null
          ? ''
          : (_smokerDisplayNameFromLiveJson(live)?.trim() ?? '');
      if (got == want || state.value.smokerDisplayName.trim() == want) {
        _adoptControllerDisplayName(want);
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  Future<String?> _activePortalDeviceId() async {
    await ControllerRegistry.instance.ensureLoaded();
    final fromRegistry = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    if (fromRegistry.isNotEmpty) {
      return LanHost.normalizeDeviceId(fromRegistry) ?? fromRegistry;
    }
    final liveId = _grillMqtt?.live?['device_id']?.toString().trim() ?? '';
    if (liveId.isNotEmpty) {
      return LanHost.normalizeDeviceId(liveId) ?? liveId;
    }
    final mqttId = _activeControllerDeviceId.trim();
    if (mqttId.isEmpty) return null;
    return LanHost.normalizeDeviceId(mqttId) ?? mqttId;
  }

  /// [fromDeviceId] is the controller that reported [name]. It is read now,
  /// with the name, so a controller switch during the save cannot put this
  /// name on another unit.
  void _adoptControllerDisplayName(String name, {String? fromDeviceId}) {
    if (_disposed || name.isEmpty || LanHost.isHardwareIdLabel(name)) return;
    if (state.value.smokerDisplayName != name) {
      state.value = state.value.copyWith(smokerDisplayName: name);
    }
    final given = fromDeviceId?.trim() ?? '';
    final source = given.isNotEmpty ? given : liveMqttDeviceId;
    unawaited(() async {
      final id = await _activePortalDeviceId();
      if (id == null || id.isEmpty) return;
      if (!ControllerCommandGate.matches(id, source)) return;
      await ControllerRegistry.instance.updateDisplayName(id, name);
    }());
  }

  /// Push VPS cloud MQTT login to the active controller (live LAN MQTT, then saved IP).
  Future<void> pushGrillPortalCloudCreds(
    Map<String, dynamic> creds, {
    PortalPushOptions options = PortalSmokerPush.resendPush,
  }) async {
    final deviceId = await _activePortalDeviceId();
    final unitHost = deviceId ?? _host;
    if (unitHost.trim().isEmpty) {
      throw StateError('Controller id unknown.');
    }
    final broker = _writeHost.trim().isNotEmpty
        ? _writeHost
        : (_grillMqtt?.boundHost ?? '');
    await PortalSmokerPush.pushCloudMqttCreds(
      unitHost: unitHost,
      creds: creds,
      preferredLanBroker: LanHost.isIpv4(broker) ? broker : null,
      activeGrillMqtt: _grillMqtt?.isConnected == true ? _grillMqtt : null,
      ble: _ble,
      options: options,
    );
  }

  /// Portal MQTT login for pushing cloud creds before a rename meta publish.
  Future<Map<String, dynamic>?> _grillPortalMqttCreds() async {
    final deviceId = await _activePortalDeviceId();
    if (deviceId == null || deviceId.isEmpty) return null;
    try {
      final fromApi = await PortalApi().fetchGrillCloudMqttCreds(deviceId);
      if (fromApi != null) return fromApi;
    } catch (e) {
      LinkTrace.instance.cloud('portal grill cloud creds api failed: $e');
    }
    // Only the portal's answer is sent to a controller. The login saved on
    // this phone can be out of date, and sending it replaces a working login
    // on the controller: the portal then refuses its recipe and cloud calls.
    return null;
  }

  /// Ask the controller for one cloud meta publish (name already set via smoker_name).
  Future<void> _kickPortalCloudAfterRename(String name) async {
    if (_disposed || name.isEmpty) return;

    final session = await SecurePrefs.readPortalSession();
    if (session == null || session.isEmpty) return;

    final trimmed = name.trim();
    try {
      _requireCommandTarget();
      final creds = await _grillPortalMqttCreds();
      if (creds != null) {
        await pushGrillPortalCloudCreds(
          creds,
          options: PortalSmokerPush.signInPush,
        );
        final deviceId = await _activePortalDeviceId();
        if (deviceId != null && deviceId.isNotEmpty) {
          await AppSetupStore.saveGrillPortalCredsPushed(deviceId, true);
        }
      }
      final cmd = {
        'smoker_name': trimmed,
        'cloud_refresh': true,
        if (creds != null) ...PortalSmokerPush.credsToCmdFields(creds),
      };
      if (_grillMqtt?.isConnected == true) {
        await _grillMqtt!.publishCmd(cmd);
      } else if (_ble.isConnected) {
        await _ble.sendCfg('SMOKER_NAME', trimmed);
        if (creds != null) {
          await PortalSmokerPush.pushCloudMqttCreds(
            unitHost: (await _activePortalDeviceId()) ?? _host,
            creds: creds,
            ble: _ble,
            bleAlreadyConnected: true,
            options: PortalSmokerPush.signInPush,
          );
        }
        await _ble.sendCommand('CFG CLOUD_REFRESH');
      }
    } catch (e) {
      LinkTrace.instance.cloud('portal cloud refresh after rename failed: $e');
    }
  }

  Future<String?> _waitForPortalDisplayName(
    String deviceId,
    String expectedName,
  ) async {
    const timeout = Duration(seconds: 28);
    const poll = Duration(seconds: 2);
    final want = expectedName.trim();
    final deadline = DateTime.now().add(timeout);
    String lastSeen = '';

    while (!_disposed && DateTime.now().isBefore(deadline)) {
      try {
        final label = await PortalApi().portalLabelForDevice(deviceId);
        if (label != null) {
          lastSeen = label;
          if (label.trim() == want) {
            return null;
          }
        }
      } catch (e) {
        LinkTrace.instance.path('portal name poll: $e');
      }
      await Future<void>.delayed(poll);
    }

    if (lastSeen.isEmpty) {
      return 'The online portal never showed "$want". The controller saved that '
          'name, but its cloud uplink did not update the server in time. Stay on '
          'home Wi‑Fi with the Control tab open—the app keeps cloud upload wired '
          'automatically. Wait a minute, then use Change again.';
    }
    return 'Online portal still shows "$lastSeen", not "$want". The controller '
        'has the new name; the server has not received a fresh cloud telemetry '
        'update yet. Stay on home Wi‑Fi on the Control tab—the app retries cloud '
        'upload automatically. Try Change again in a minute.';
  }

  /// Phone is on Fahrenheit: push to grill as soon as LAN MQTT is up (pairing does not send units).
  Future<void> _syncGrillTempUnitsFromPhone() async {
    await syncGrillTempUnitsFromPhone();
  }

  /// After BLE Wi-Fi setup or any connect when the app stays on Fahrenheit.
  Future<void> syncGrillTempUnitsFromPhone({int retries = 1}) async {
    if (_userChoseCelsius || _disposed) return;
    final attempts = retries < 1 ? 1 : retries;
    for (var i = 0; i < attempts; i++) {
      if (_disposed) return;
      await _pushGrillUnitsFahrenheit();
      if (i + 1 >= attempts) return;
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
  }

  /// SSE / live stream. Do not POST on this client — the open `/events`
  /// response holds the connection and iOS will not deliver writes.
  final http.Client _client;

  /// Cook commands and ack reads. Separate from [ _client ].
  final http.Client _cmd;
  GrillMqtt? _grillMqtt;
  final ValueNotifier<DeviceState> state = ValueNotifier(DeviceState.empty);
  final ValueNotifier<CommandPathSettings> commandPath =
      ValueNotifier(const CommandPathSettings());
  final ValueNotifier<CommandPathPrompt?> pathPrompt = ValueNotifier(null);
  final ValueNotifier<GrillFirmwareAlert?> grillFirmwareAlert =
      ValueNotifier(null);
  final ValueNotifier<int> grillFirmwareUpdateUiSignal = ValueNotifier(0);
  /// Firmware screen is on the Settings stack.
  final ValueNotifier<bool> firmwareScreenOpen = ValueNotifier(false);
  /// A firmware update session is running, including the reboot gap.
  final ValueNotifier<bool> firmwareUpdateActive = ValueNotifier(false);

  /// Ignore a live "not updating" packet right after the phone starts an
  /// update. Status is published before the radio sets fw_update_active.
  DateTime? _firmwareUiHoldUntil;
  final ValueNotifier<String> updateNotice = ValueNotifier('');
  /// Set while a current alert is being posted. Cleared once the radio is acked.
  final ValueNotifier<CookAlert?> cookAlert = ValueNotifier(null);
  CookAlert? _heldRecipeAlert;
  final ValueNotifier<int> tempsLookTick = ValueNotifier(0);
  final ValueNotifier<int> controllerSwitchTick = ValueNotifier(0);
  bool tempsLookFromController = false;
  List<String> probeNamesLive = const ['', '', '', ''];
  List<String> tempsColorsLive = const ['', '', '', '', '', '', ''];
  List<String> tempsBarsLive = const ['', '', '', ''];
  /// Per-probe Alert-at on/off the controller reports (P1 to P4).
  List<bool> tempsAlertsLive = const [false, false, false, false];

  /// True after live status includes temps_alert_f. P1-P4 banners then come
  /// from the controller alert, not from this phone's own climb check.
  var tempsAlertFromController = false;

  /// Portal All Temps (integration probes). Only the HA panel link uses it.
  Future<Map<String, dynamic>?> fetchAllTemps({bool refresh = false}) async => null;

  Future<bool> portalSignedIn() async => false;
  late final CookAlertCoordinator _cookAlertGate = CookAlertCoordinator(
    deliver: (alert) {
      if (cookAlert.value?.id != alert.id) cookAlert.value = alert;
      unawaited(_postCookAlert(alert));
    },
  );
  /// Bumps when the MQTT session drops or reconnects. Wi-Fi settings listens.
  final ValueNotifier<int> mqttStatsTick = ValueNotifier(0);
  int mqttSessionDrops = 0;
  int mqttReconnects = 0;
  String mqttLastNote = 'Idle';
  bool _mqttRecovering = false;
  final ValueNotifier<UpdateCheck> updateCheck = ValueNotifier(UpdateCheck.empty);
  Map<String, dynamic>? _lastGoodPortalFirmware;
  String _lastGoodPortalFirmwareDeviceId = '';
  static const _childproofEnabledNotice =
      'Childproof lock enabled on the controller';
  Future<void>? _pathPrefsFuture;
  GrillMqtt? _cloudMqtt;
  var _cloudBusy = false;
  /// Cloud TLS only. First retry is random inside 10 s, then the cap doubles to 60 s.
  DateTime? _cloudBackoffUntil;

  /// Cloud view: ends the view when the cloud feed goes quiet.
  Timer? _cloudViewTimer;
  DateTime? _cloudViewRetestAt;
  bool _cloudViewRetestBusy = false;

  /// Controller LAN address last reported on cloud `/telemetry/meta`.
  String _cloudMetaLanIp = '';

  /// Last cloud-login refusal already written to the link log.
  String _cloudLoginNote = '';
  int _cloudBackoffCapMs = 10000;
  var _appForeground = true;
  var _cloudRefreshHold = false;
  var _cloudSyncScheduled = false;
  var _cloudSyncing = false;
  var _cloudSyncDirty = false;
  var _grillSnapshotTrusted = false;

  String _host = '';
  String _writeHost = '';
  /// Active profile device id (`chainsmoker1pot-xxxxx`) after a controller switch.
  String _activeControllerDeviceId = '';
  String _verifiedLiveDeviceId = '';
  DateTime? _wrongUnitMqttUntil;
  /// Typed on the phone. When set, MQTT and HTTP use only this address.
  String _manualIp = '';
  int _port = 80;
  bool _splitMcuBonjour = false;
  StreamSubscription<List<int>>? _eventsSub;
  bool _disposed = false;
  bool _intentionalDisconnect = false;
  bool _keepAlive = false;
  bool _demoPaused = false;
  bool _clockSyncArmed = false;
  bool _clockSyncSending = false;
  /// The cook link's handle on the phone's one Bluetooth link. While a setup
  /// screen owns that link this handle reads as not connected and cannot
  /// scan, connect, disconnect or write.
  final BleProvisionClient _ble = BleProvisionClient.cook;
  bool _wifiEverConnected = false;
  bool _watchdogBusy = false;
  bool _vpnMove = false;
  Future<void>? _tunnelJob;
  DateTime? _lastLiveAt;
  DateTime? _brokerSince;
  DateTime? _homeLanPreferNextAt;
  String? _lastVpnNote;
  String? _lastPathLogSignature;
  DateTime? _vpnMqttBackoffUntil;
  String? _lastVpnMqttFailLog;
  bool _pollBusy = false;
  Timer? _watchdog;
  Timer? _poll;
  static const _foregroundPollInterval = Duration(seconds: 2);
  static const _backgroundPollInterval = Duration(seconds: 30);
  var _appBackgroundRefresh = false;
  bool _phoneLanWifiActive = false;

  /// False until the first interface read. Startup must not look like "Wi-Fi off".
  bool _phoneWifiKnown = false;

  bool get _phoneWifiDown => _phoneWifiKnown && !_phoneLanWifiActive;

  bool _phoneBleAdapterOn = false;
  bool _portalEmailConfigured = false;
  bool _userChoseCelsius = false;
  DateTime? _lastGrillUnitsFPushAt;
  DateTime? _mqttConnectBackoffUntil;
  int _mqttConnectFailStreak = 0;

  // ---- Per-link path state. Data priority: BLE > home LAN MQTT > VPN MQTT. ----
  /// BLE latched as the cook data path (RSSI enter -70 x3 reads, exit < -78 x2).
  bool _bleActive = false;
  int _bleStrongReads = 0;
  int _bleWeakReads = 0;
  DateTime? _bleCsvAt;
  String _bleName = '';
  DateTime? _bleAutoNextAt;
  bool _bleAutoBusy = false;

  /// Lightweight TCP probe of the grill broker on its LAN address (standby LAN).
  DateTime? _lanProbeOkAt;
  int _lanProbeStreak = 0;
  DateTime? _lanProbeNextAt;
  DateTime? _lanReturnCooldownUntil;

  /// When the phone Wi-Fi radio last came back. The first dials after that
  /// can miss while the phone is still joining.
  DateTime? _phoneWifiBackAt;

  bool get _phoneWifiRejoining {
    final at = _phoneWifiBackAt;
    return at != null &&
        _phoneLanWifiActive &&
        DateTime.now().difference(at) < const Duration(seconds: 20);
  }
  bool _lanSwitchBusy = false;

  /// In-app tunnel must read down for a while before the VPN badge is dropped
  /// (Wi-Fi <-> cellular makes tsnet rebind; that is not a VPN outage).
  DateTime? _tunnelDownSince;
  static const _tunnelDownGrace = Duration(seconds: 15);

  /// Planned path change (e.g. Wi-Fi -> cellular): no reconnect banner.
  DateTime? _handoverUntil;
  String _handoverTarget = '';
  static const _handoverWindow = Duration(seconds: 45);
  bool? _lastPhoneWifi;
  static final GrillMqtt _matcher = GrillMqtt(onLive: (_) {});

  int _cookCmdGen = 0;
  int _setpointCmdGen = 0;

  /// After a setpoint command, ignore a controller temperature that still
  /// shows the previous value. A matching report ends the hold early.
  static const _setpointReadbackHold = Duration(seconds: 2);
  DateTime? _setpointReadbackUntil;
  double? _setpointReadbackF;
  int _splitCmdSeq = 0;
  int _splitCmdId = 0;
  Completer<String?>? _splitCmdWait;
  Map<String, dynamic>? _splitCmdFields;
  Future<void> _splitCookChain = Future<void>.value();
  bool _splitWsReconnecting = false;
  DateTime? _splitWsBackoffUntil;
  DateTime? _splitWsHoldUntil;
  String? _lastSplitConnectLog;
  DateTime? _lastSplitConnectLogAt;
  DateTime? _splitFailUntil;
  String _splitFailMsg = '';

  /// Childproof switch and timer paint immediately. Live status keeps the
  /// painted value until this command is confirmed or fails.
  bool? _holdChildproofOn;
  bool? _childproofOnConfirmed;
  int _childproofOnSends = 0;
  Future<void>? _childproofOnChain;
  int? _holdChildproofIdle;
  int? _childproofIdleConfirmed;
  Future<void>? _childproofIdleChain;
  Future<void> _tempsLookChain = Future<void>.value();
  String _tempsLooksSyncedFor = '';
  Future<void>? _tempsLooksSyncing;

  /// Cook fields the controller has not echoed yet. Live packets keep these
  /// until the controller's own snapshot matches, so a status that left
  /// before the command cannot paint the old mode, setpoint, or smoke level.
  Map<String, dynamic>? _pendingCook;
  Map<String, dynamic>? _pendingCookBaseline;
  DateTime? _cookHoldUntil;
  int? _cookEchoTs;
  Map<String, dynamic>? _lastCookLive;

  /// Latest cook fields from the standby Bluetooth notify. Used to confirm a
  /// Wi-Fi command while that link is up. It does not paint the screen.
  Map<String, dynamic>? _bleStandbyCook;
  bool _haStatusChecksEnabled = false;
  bool _phoneBleSetupComplete = false;
  String _lastPanelStatusEcho = '';
  bool _reconcileGrillTrustBusy = false;
  bool _grillTrustMismatchNotified = false;
  bool _grillReprovisionSignaled = false;
  Completer<Map<String, dynamic>>? _provisionLiveProbe;
  String _savedLanHost = '';
  DateTime? _lastNetworkHttpRefresh;
  bool _networkRefreshBusy = false;
  static const _networkRefreshInterval = Duration(seconds: 30);
  bool _cloudVersionCheckRunning = false;
  DateTime? _lastCloudVersionCheckAt;

  /// Panel factory reset or unprovisioned grill while phone still has setup_done.
  VoidCallback? onGrillRequiresBleSetup;

  /// Panel Reset to factory defaults. The phone forgets this controller.
  VoidCallback? onGrillFactoryResetFromPanel;
  bool _panelFactoryResetSeen = false;

  /// setup_done on phone but grill reports unpaired (e.g. panel factory reset).
  VoidCallback? onGrillTrustMismatch;
  bool _mqttNeedsBleRepair = false;
  DateTime? _mqttAuthBackoffUntil;

  /// Fired when the phone adopts the grill's LAN hostname (MAC-based mDNS).
  void Function(String displayHost)? onConfiguredHostChanged;

  String get host => _host;
  int get port => _port;

  /// Phone finished BLE setup and stored this grill's hostname.
  bool get phoneBleSetupComplete => _phoneBleSetupComplete;

  String wifiSummaryLabel(DeviceState s) {
    final reported = s.wifiIp.trim();
    final ip = reported.isNotEmpty ? reported : connectedIpv4;
    return NetworkDisplay.wifiSummary(
      wifiSsid: s.wifiSsid,
      grillWifiStaUp: s.grillWifiStaUp,
      mqttLive: _mqttLive,
      connected: s.connected,
      wifiIp: ip,
    );
  }

  String smokerHostSummary(DeviceState s) => NetworkDisplay.smokerHost(
        lanHostname: s.lanHostname,
        savedLanHost: _savedLanHost,
        connectedIpv4: connectedIpv4,
        linkHost: _host,
      );

  /// Controller SSID/hostname via LAN HTTP when available; cook data is MQTT.
  Future<void> refreshSmokerNetworkInfo({bool force = false}) async {
    await _refreshNetworkInfo(force: force);
  }

  String wifiDetailHostLabel(DeviceState s) => NetworkDisplay.wifiDetailHost(
        lanHostname: s.lanHostname,
        savedLanHost: _savedLanHost,
        linkHost: _host,
      );

  /// `device_id` on the current home-LAN `cst/live` snapshot (C5 radio id).
  String get liveMqttDeviceId =>
      _grillMqtt?.live?['device_id']?.toString().trim() ?? '';

  /// Friendly name from the live `cst/live` JSON (NVS on the active controller).
  String get liveSmokerDisplayName {
    final raw = _grillMqtt?.live?['smoker_display_name'];
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return state.value.smokerDisplayName.trim();
  }

  BleProvisionClient get ble => _ble;

  String? _grillMqttStorageId() {
    if (_activeControllerDeviceId.isNotEmpty) {
      return LanHost.normalizeDeviceId(_activeControllerDeviceId) ??
          _activeControllerDeviceId;
    }
    return LanHost.canonicalUnitHost(
      savedHost: _host,
      grillLanHostname: state.value.lanHostname,
      mqttDeviceId: state.value.lanHostname,
    );
  }

  /// Fetch per-grill LAN MQTT login over paired BLE and store by grill id.
  Future<bool> syncLocalMqttFromBle({bool force = false}) async {
    if (!_ble.isConnected) return false;
    final grillId = _grillMqttStorageId();
    if (grillId == null || grillId.isEmpty) return false;
    if (!force) {
      final existing = await AppSetupStore.loadLocalMqttCreds(grillId);
      if (existing != null) {
        _grillMqtt?.setCredentials(existing.user, existing.pass);
        _mqttNeedsBleRepair = false;
        return true;
      }
    }
    try {
      final paired = await _ble.fetchPairedFromGrill();
      if (!paired) return false;
      final creds = await _ble.queryLocalMqttCreds();
      await AppSetupStore.saveLocalMqttCreds(
        grillId,
        user: creds.user,
        pass: creds.pass,
      );
      _grillMqtt ??= _newGrillMqtt();
      _grillMqtt!.setCredentials(creds.user, creds.pass);
      _mqttNeedsBleRepair = false;
      _mqttAuthBackoffUntil = null;
      return true;
    } catch (e) {
      LinkTrace.instance.ble('local mqtt creds: $e');
      return false;
    }
  }

  /// IPv4 of the controller this session is using.
  String get connectedIpv4 {
    final reported = state.value.wifiIp.trim();
    if (LanHost.isIpv4(reported)) return reported;
    final api = _apiHost();
    return LanHost.isIpv4(api) ? api : '';
  }
  /// REST/SSE target. Prefer grill LAN IPv4 over `.local` (iOS writes often fail on mDNS).
  String get baseUrl => 'http://${_apiHost()}:$_port';

  String _apiHost() {
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (_mqttLive && TailnetHost.isTailnetIpv4(bound)) return bound;
    if (LanHost.isIpv4(_manualIp)) return _manualIp;
    if (TailnetHost.isTailnetIpv4(_host)) return _host;
    if (LanHost.isIpv4(_writeHost)) return _writeHost;
    final ip = state.value.wifiIp.trim();
    if (LanHost.isIpv4(ip)) return ip;
    if (LanHost.isIpv4(_host)) return _host;
    return _host;
  }

  Future<void> _refreshWriteHost() async {
    if (LanHost.isIpv4(_manualIp)) {
      _writeHost = _manualIp;
      return;
    }
    final ip = state.value.wifiIp.trim();
    if (LanHost.isIpv4(ip)) {
      _writeHost = ip;
      return;
    }
    final last = await AppSetupStore.loadLastLanIpForActiveDevice();
    if (last != null && LanHost.isIpv4(last.trim())) {
      _writeHost = last.trim();
    }
  }

  static const wifiConnectingLabel = 'Wi-Fi connecting';
  static const wifiReconnectingLabel = 'Wi-Fi reconnecting';

  static const disconnectedLinkLabel = wifiReconnectingLabel;

  static const cellularVpnConnectingLabel = 'Connecting VPN on cellular…';

  static const noValidRemoteLabel =
      'No valid remote connection could be established.';

  static const remoteUnavailableLabel = noValidRemoteLabel;

  /// Offline on LTE with remote VPN commands intentionally off (not a failed connect).
  static const remoteVpnCommandsOffLabel =
      'Use home Wi-Fi or Bluetooth for the grill';

  /// Paired controller: home Wi-Fi and BLE both failed and VPN commands are off.
  static const smokerNotRespondingLabel = 'Controller not responding';
  static const controllerSyncingLabel = 'Syncing with controller…';

  bool _remoteVpnCommandsOn() => commandPath.value.remoteVpnCommands;

  String _cellularOfflineLinkLabel() {
    if (!_remoteVpnCommandsOn()) {
      return remoteVpnCommandsOffLabel;
    }
    return cellularVpnConnectingLabel;
  }

  bool _linkLabelIsVpnAttempt(String label) {
    final t = label.trim();
    return t == cellularVpnConnectingLabel ||
        t.startsWith('Connecting VPN') ||
        t.startsWith('Checking VPN') ||
        t.startsWith('Switching to VPN') ||
        t.startsWith('Tailscale app:') ||
        t.startsWith('In-app VPN:') ||
        t.startsWith('In-app phone VPN') ||
        t.startsWith('VPN retry in') ||
        t.startsWith('Cellular:');
  }

  void _notePhoneWifi(bool wifi) {
    final prev = _lastPhoneWifi;
    final first = !_phoneWifiKnown;
    _phoneWifiKnown = true;
    _phoneLanWifiActive = wifi;
    _lastPhoneWifi = wifi;
    if ((prev != null && prev != wifi) || (first && !wifi)) {
      _onPhoneWifiChanged(wifi);
    }
  }

  Future<void> _refreshPhoneRadios() async {
    final wifi = await PhoneWifiInfo.hasLanWifiIpv4();
    _notePhoneWifi(wifi);
    _phoneBleAdapterOn = await bleAdapterIsOn();
  }

  bool get _inHandover {
    final until = _handoverUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _beginHandover(String target, String why) {
    if (_disposed) return;
    _handoverUntil = DateTime.now().add(_handoverWindow);
    _handoverTarget = target;
    LinkTrace.instance.path('handover -> $target: $why');
    _publishLinkPaths();
  }

  void _endHandover(String how) {
    if (_handoverUntil == null) return;
    _handoverUntil = null;
    LinkTrace.instance.path('handover to $_handoverTarget done: $how');
    _handoverTarget = '';
  }

  bool _recentlyLive() {
    if (_mqttLive || state.value.connected) return true;
    final last = _lastLiveAt ?? _brokerSince;
    return last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 30);
  }

  /// Phone moved between Wi-Fi and cellular. Keep the tunnel, switch the data
  /// path quietly, never retry the LAN address over cellular.
  void _onPhoneWifiChanged(bool wifi) {
    if (_disposed) return;
    LinkTrace.instance.path(
      wifi
          ? 'Phone Wi-Fi back on: probing home LAN broker'
          : commandPath.value.useBleForLocal
              ? 'Phone Wi-Fi off: Bluetooth is the cook path'
              : 'Phone Wi-Fi off (cellular): VPN stays up, cook MQTT -> grill tailnet',
    );
    _lanProbeStreak = 0;
    _lanProbeOkAt = null;
    if (wifi && _ble.isConnected) {
      unawaited(_ble.setStandbyDuty(fast: false));
    }
    if (!wifi) {
      _vpnMqttBackoffUntil = null;
      if (commandPath.value.useBleForLocal) {
        // The home broker socket can still look up after the phone radio is off.
        if (_grillMqttOnHomeBroker) {
          unawaited(_grillMqtt?.close());
        }
        if (_ble.isConnected) {
          _bleActive = true;
          unawaited(_ble.setStandbyDuty(fast: true));
          LinkTrace.instance.path('Phone Wi-Fi off: BLE is the data path');
        } else {
          _bleAutoNextAt = null;
          unawaited(_maybeAutoBle());
        }
      } else if (!_bleLinkLive && _remoteVpnCommandsOn()) {
        final bound = _grillMqtt?.boundHost ?? '';
        if (!TailnetHost.isTailnetIpv4(bound) && _recentlyLive()) {
          _beginHandover('vpn', 'Wi-Fi dropped');
        }
        unawaited(_followPhoneNetwork());
      } else if (!_bleLinkLive && !_remoteVpnCommandsOn()) {
        _markDisconnectedReconnecting();
      }
    } else {
      _lanProbeNextAt = null;
      _lanReturnCooldownUntil = null;
      _phoneWifiBackAt = DateTime.now();
      // Left over from the time Wi-Fi was off. The phone is joining now.
      final cur = state.value;
      if (!cur.connected &&
          !_mqttLive &&
          cur.linkLabel.trim() == smokerNotRespondingLabel) {
        state.value = cur.copyWith(
          linkLabel: wifiReconnectingLabel,
          statusMsg: cur.statusMsg.trim() == smokerNotRespondingLabel
              ? ''
              : cur.statusMsg,
        );
      }
    }
    _kickPhoneTunnel();
    _publishLinkPaths();
    unawaited(_cloudViewRetest(now: true));
  }

  bool get _bleCsvFresh {
    final at = _bleCsvAt;
    return at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 3);
  }

  /// BLE is carrying cook data (strong RSSI latch + live GATT status).
  bool get _bleDataPathReady => _bleActive && _ble.isConnected && _bleCsvFresh;

  /// GATT to the grill is up. Cook traffic uses it only when Wi-Fi is down.
  bool get _bleLinkLive => _ble.isConnected;

  /// The controller accepted an acknowledged write on this link: the phone is
  /// paired with it and the link is encrypted.
  bool _bleSecure = false;

  /// Pairing was refused or not answered. No more quiet connects (each one
  /// would put a pairing prompt on the phone and a code on the panel) until
  /// the Bluetooth switch is toggled or the controller changes.
  bool _bleSecureFailed = false;

  /// The connected advert is the active controller.
  bool _bleUnitMatch = false;

  /// Bluetooth may carry cook commands to the active controller.
  bool get _bleCookTargetOk =>
      commandPath.value.useBleForLocal &&
      _ble.isConnected &&
      _bleSecure &&
      _bleUnitMatch;

  /// After a cook-link connect: check the advert against the active
  /// controller, then make the link one the controller takes commands on.
  Future<void> _secureCookBle(String advertName) async {
    _bleSecure = false;
    final want = await _activeUnitHostId();
    _bleUnitMatch = want != null &&
        want.isNotEmpty &&
        _bleAdvertMatchesUnit(advertName, want);
    if (_disposed || !_ble.isConnected) return;
    final ok = await _ble.secureLink();
    if (_disposed) return;
    _bleSecure = ok;
    if (ok) {
      _bleSecureFailed = false;
      LinkTrace.instance.path('BLE link paired and encrypted ($advertName)');
      return;
    }
    final err = _ble.lastSecureLinkError;
    // A drop while iOS saves the bond is not a refused pair. The reconnect
    // uses that bond and does not raise another pairing request.
    if (err != null && BleProvisionClient.isLinkDrop(err)) {
      _bleSecureFailed = false;
      LinkTrace.instance.path(
        'BLE link dropped during pairing ($advertName); reconnecting',
      );
      return;
    }
    _bleSecureFailed = true;
    LinkTrace.instance.path(
      err != null && BleProvisionClient.isStalePhoneBond(err)
          ? 'BLE: phone holds an old pairing for $advertName. Forget it in the phone Bluetooth settings.'
          : 'BLE: $advertName did not accept this phone. No Bluetooth commands until it is paired.',
    );
    try {
      await _ble.disconnect();
    } catch (_) {}
  }

  /// LAN MQTT session on a home-LAN address (not Tailscale). Same gate as
  /// [activePath] `lan` and live `cst/live` on the controller broker.
  bool get _grillMqttOnHomeBroker {
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    return _mqttLive && bound.isNotEmpty && !TailnetHost.isTailnetIpv4(bound);
  }

  bool get _lanCookLive => _grillMqttOnHomeBroker;

  /// Recompute the per-link badges and the one active data path.
  void _publishLinkPaths() {
    if (_disposed) return;
    final cachedLive = _grillMqtt?.live;
    if (!_grillSnapshotTrusted &&
        cachedLive != null &&
        _liveJsonHasValidCookTelemetry(cachedLive)) {
      _grillSnapshotTrusted = true;
      _lastLiveAt ??= DateTime.now();
    }
    _noteCloudSessionNeed();
    final now = DateTime.now();
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    final live = _mqttLive;
    final mqttVpn = live && TailnetHost.isTailnetIpv4(bound);
    final mqttOnHomeBroker = _grillMqttOnHomeBroker;
    final bleUp = _ble.isConnected;
    if (!bleUp) {
      _bleActive = false;
      _bleStrongReads = 0;
      _bleWeakReads = 0;
    }
    final probe = _lanProbeOkAt;
    final lanProbeOk =
        probe != null && now.difference(probe) < const Duration(seconds: 30);
    // Wi-Fi badge: phone on home LAN and/or live LAN MQTT on a LAN address.
    final lanUp = _phoneLanWifiActive || mqttOnHomeBroker;
    final vpnUp = state.value.phoneTunnelUp || mqttVpn;
    var active = '';
    var target = '';
    final bleForCook = commandPath.value.useBleForLocal && bleUp;
    final vpnForCmd = commandPath.value.remoteVpnCommands && (mqttVpn || vpnUp);
    final freshLive = _liveSnapshotFresh();
    final homeLanLive = _homeLanLiveSnapshotUsable();
    final snapOk =
        cachedLive != null && _liveJsonHasValidCookTelemetry(cachedLive);
    // Phone Wi-Fi is already gone: Bluetooth now, even if the old MQTT
    // socket or a fresh snapshot still looks like the LAN path.
    if (PhoneLinkPolicy.bleTakesPathNow(
      phoneWifiKnownDown: _phoneWifiDown,
      useBleForLocal: commandPath.value.useBleForLocal,
      bleConnected: bleUp,
    )) {
      active = 'ble';
      target = _bleName;
    } else if (_phoneLanWifiActive &&
        mqttOnHomeBroker &&
        live &&
        (snapOk || _liveSnapshotFresh())) {
      if (snapOk) {
        _grillSnapshotTrusted = true;
        _lastLiveAt ??= DateTime.now();
      }
      active = 'lan';
      target = bound.isNotEmpty ? bound : _resolvedHomeBrokerIpv4();
    } else if (_phoneLanWifiActive &&
        _splitUnit &&
        (_splitWsReconnecting || _splitLanHoldActive()) &&
        _liveSnapshotFresh() &&
        state.value.linkLabel.trim() != smokerNotRespondingLabel &&
        state.value.statusMsg.trim() != smokerNotRespondingLabel) {
      // A brief drop can keep the last cook path. A dead controller, or one
      // that is not answering, must not light the Wi-Fi mark.
      active = 'lan';
      final ip = state.value.wifiIp.trim();
      target = ip.isNotEmpty ? ip : _host;
    } else if (_splitUnit &&
        !_mqttLive &&
        bleForCook &&
        _bleDataPathReady) {
      active = 'ble';
      target = _bleName;
    } else if (_grillSnapshotTrusted && !(mqttOnHomeBroker && live)) {
      if (bleForCook && _bleDataPathReady && !_splitUnit) {
        active = 'ble';
        target = _bleName;
      } else if (vpnForCmd && mqttVpn && freshLive) {
        active = 'vpn';
        target = bound.isNotEmpty ? bound : 'tailnet';
      }
    }
    final grillDataLive = active.isNotEmpty;
    if (_handoverUntil != null &&
        (active == _handoverTarget || active == 'ble')) {
      _endHandover('$active $target');
    }
    final handover = _inHandover;
    if (!handover && _handoverUntil != null) {
      _endHandover('timed out');
    }
    final cur = state.value;
    final cp = commandPath.value;
    final portalConfigured = _portalEmailConfigured &&
        cp.emailVerified &&
        cp.sendCookData;
    // Home Cloud mark: this phone's VPS session after CONNACK. The controller's
    // own cloud flag (cloudConnected) does not light it.
    final portalConnected = _cloudMqtt?.isConnected ?? false;
    final portalUp = portalConfigured && portalConnected;
    final portalVisible = portalUp;
    final cloudView = !_demoPaused &&
        PhoneLinkPolicy.cloudViewLive(
          cookPathLive: grillDataLive,
          cloudReaderUp: portalUp,
          lastFreshCloudAt: _cloudMqtt?.lastFreshPublishAt,
          holding: cur.cloudViewLive,
        );
    if (cur.cloudViewLive != cloudView) {
      LinkTrace.instance.path(
        cloudView
            ? 'data path: none -> cloud (view only, no commands)'
            : 'cloud view ended: $active $target is up',
      );
      _noteCloudViewChanged(cloudView);
    }
    if (cur.bleLinkUp == bleUp &&
        cur.cloudViewLive == cloudView &&
        cur.lanLinkUp == lanUp &&
        cur.vpnLinkUp == vpnUp &&
        cur.portalCloudVisible == portalVisible &&
        cur.portalCloudUp == portalUp &&
        cur.activePath == active &&
        cur.activeTarget == target &&
        cur.pathHandover == handover &&
        cur.grillDataLive == grillDataLive) {
      return;
    }
    if (cur.activePath != active) {
      LinkTrace.instance.path(
        'data path: ${cur.activePath.isEmpty ? "none" : cur.activePath} -> '
        '${active.isEmpty ? "none" : "$active $target"} '
        '(ble=$bleUp lan=$lanUp vpn=$vpnUp)',
      );
    }
    var next = cur.copyWith(
      bleLinkUp: bleUp,
      lanLinkUp: lanUp,
      vpnLinkUp: vpnUp,
      portalCloudVisible: portalVisible,
      portalCloudUp: portalUp,
      activePath: active,
      activeTarget: target,
      pathHandover: handover,
      grillDataLive: grillDataLive,
      cloudViewLive: cloudView,
    );
    if (_splitUnit && _mqttLive && active == 'lan') {
      _splitReleaseBleAfterLan();
      final link = next.linkLabel.trim();
      final staleLink = link == wifiConnectingLabel ||
          link == wifiReconnectingLabel ||
          link == 'Connecting…';
      final bleStatus = _statusMsgIsBleProvisioning(next.statusMsg);
      if (staleLink || bleStatus || !next.connected) {
        next = next.copyWith(
          connected: true,
          linkLabel: 'Wi-Fi',
          statusMsg: bleStatus ? '' : next.statusMsg,
        );
      }
    }
    state.value = next;
  }

  /// A Wi-Fi, Bluetooth, or VPN link the phone can send commands on. A home
  /// broker socket left over after the phone's Wi-Fi went off does not count.
  bool get _localCookPathUp {
    if (_bleLinkLive) return true;
    if (!_mqttLive) return false;
    if (_grillMqttOnHomeBroker && _phoneWifiDown) return false;
    return true;
  }

  void _noteCloudViewChanged(bool on) {
    _cloudViewTimer?.cancel();
    _cloudViewTimer = null;
    _cloudViewRetestAt = null;
    if (!on || _disposed) return;
    // The watchdog can sit in a long VPN dial. This ends the view on time.
    _cloudViewTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) {
        _cloudViewTimer?.cancel();
        _cloudViewTimer = null;
        return;
      }
      _publishLinkPaths();
      unawaited(_cloudViewRetest());
    });
  }

  /// Cloud view: try Wi-Fi, Bluetooth, and VPN again every 10 s. [now] skips
  /// the wait after the phone changes network or the controller reports a
  /// new address.
  Future<void> _cloudViewRetest({bool now = false}) async {
    if (_disposed || !_keepAlive || _demoPaused) return;
    if (!state.value.cloudViewLive || _cloudViewRetestBusy) return;
    if (firmwareUpdateActive.value) return;
    final at = DateTime.now();
    final next = _cloudViewRetestAt;
    if (!now && next != null && at.isBefore(next)) return;
    _cloudViewRetestAt = at.add(PhoneLinkPolicy.cloudViewRetestEvery);
    _cloudViewRetestBusy = true;
    try {
      await _refreshPhoneRadios();
      LinkTrace.instance.path(
        'cloud view: retest wifi=$_phoneLanWifiActive '
        'ble=${commandPath.value.useBleForLocal} vpn=${_remoteVpnCommandsOn()}',
      );
      // Bluetooth setup owns the one link. The cook link stays out of its way.
      if (!BleProvisionClient.setupOwns && commandPath.value.useBleForLocal) {
        _bleAutoNextAt = null;
        unawaited(_maybeAutoBle());
      }
      if (_phoneLanWifiActive) {
        // The reconnect loop dials the saved address. Clear its waits so the
        // next pass goes out now.
        _homeLanPreferNextAt = null;
        _lanProbeNextAt = null;
        unawaited(_maybeLanProbe());
      }
      _schedulePersistentReconnect();
      await _followPhoneNetwork();
    } finally {
      _cloudViewRetestBusy = false;
      _publishLinkPaths();
    }
  }

  bool _liveSnapshotFresh() {
    final last = _lastLiveAt;
    return last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 20);
  }

  /// IPv4 the phone used for this home MQTT session (bound host may be mDNS).
  String _resolvedHomeBrokerIpv4() {
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (LanHost.isIpv4(bound) && !TailnetHost.isTailnetIpv4(bound)) {
      return bound;
    }
    for (final raw in [_writeHost, _manualIp, state.value.wifiIp]) {
      final t = raw.trim();
      if (LanHost.isIpv4(t) && !TailnetHost.isTailnetIpv4(t)) return t;
    }
    return '';
  }

  /// Home LAN: trust cached cst/live between 5 s heartbeats (avoid "Syncing…").
  bool _homeLanLiveSnapshotUsable() {
    if (_liveSnapshotFresh()) return true;
    if (!_mqttLive || !_grillMqttOnHomeBroker) {
      return false;
    }
    final snap = _grillMqtt?.live;
    return snap != null && _liveJsonHasValidCookTelemetry(snap);
  }

  bool _liveJsonHasValidCookTelemetry(Map<String, dynamic> j) {
    final kind = j['kind']?.toString();
    if (kind == 'live' || kind == 'status') return true;
    if (j.containsKey('firepot_tc')) return true;
    if (_liveChamberF(j) != null || _liveFirepotF(j) != null) return true;
    if (j['go'] is bool) return true;
    if (j['setpoint_f'] is num) return true;
    if (j['firmware_version'] is String &&
        (j['firmware_version'] as String).trim().isNotEmpty) {
      return true;
    }
    for (final key in const ['status', 'status_msg']) {
      final st = j[key];
      if (st is String) {
        final t = st.trim();
        if (t.isNotEmpty &&
            t.toLowerCase() != 'unknown' &&
            !GrillBleTrust.isPairingReadyLine(t)) {
          return true;
        }
      }
    }
    return false;
  }

  bool _bleCsvHasValidCookTelemetry(String csv) {
    final parts = csv.split(',');
    if (parts.length < 5) return false;
    final chamber = int.tryParse(parts[1].trim());
    final firepot = int.tryParse(parts[3].trim());
    if (_cookTempF(chamber) != null) return true;
    if (_cookTempF(firepot) != null) return true;
    if (parts.length >= 15) {
      final status = parts.sublist(14).join(',').trim();
      if (status.isNotEmpty && !GrillBleTrust.isPairingReadyLine(status)) {
        return true;
      }
    }
    return false;
  }

  /// On each cold start: drop stale grill telemetry; keep phone SET only.
  void resetGrillDisplayForLaunch() {
    if (_disposed) return;
    _grillSnapshotTrusted = false;
    _lastLiveAt = null;
    final setF = state.value.setpointF;
    final unitsF = state.value.unitsFahrenheit;
    state.value = DeviceState(
      setpointF: setF,
      unitsFahrenheit: unitsF,
      linkLabel: wifiConnectingLabel,
    );
    _publishLinkPaths();
  }

  /// Blank chamber / firepot until the next valid live snapshot (SET unchanged).
  void clearLiveTempsUntilValid() {
    resetGrillDisplayForLaunch();
  }

  /// Controller switch: drop Go, mode, temps, and the previous setpoint.
  void clearCookStateForControllerSwitch() {
    if (_disposed) return;
    _grillSnapshotTrusted = false;
    _verifiedLiveDeviceId = '';
    _lastLiveAt = null;
    _bleSecure = false;
    _bleSecureFailed = false;
    _bleUnitMatch = false;
    state.value = ControllerCommandGate.clearedForSwitch(state.value);
    controllerSwitchTick.value++;
    _publishLinkPaths();
  }

  bool _splitCommandTargetOk() {
    if (!_splitUnit) return false;
    if (_mqttLive) {
      final active = _activeControllerDeviceId.trim();
      final liveId = _verifiedLiveDeviceId.trim();
      if (active.isEmpty) return false;
      if (liveId.isEmpty) return false;
      return ControllerCommandGate.matches(active, liveId);
    }
    // Wi-Fi is down. A paired Bluetooth link to this controller's own advert
    // is the target.
    return _bleCookTargetOk;
  }

  bool get commandTargetVerified {
    if (_splitCommandTargetOk()) return true;
    return ControllerCommandGate.matches(
      _activeControllerDeviceId,
      _verifiedLiveDeviceId,
    );
  }

  bool get controllerIdentityMismatch {
    final active = _activeControllerDeviceId.trim();
    if (active.isEmpty || !state.value.connected) return false;
    final live = liveMqttDeviceId.trim();
    if (live.isNotEmpty) {
      return !ControllerCommandGate.matches(active, live);
    }
    final verified = _verifiedLiveDeviceId.trim();
    if (verified.isEmpty) return false;
    return !ControllerCommandGate.matches(active, verified);
  }

  void _requireCommandTarget() {
    if (state.value.cloudViewLive) {
      throw StateError(PhoneLinkPolicy.cloudViewLockedMessage);
    }
    if (_splitCommandTargetOk()) return;
    ControllerCommandGate.requireMatch(
      _activeControllerDeviceId,
      _verifiedLiveDeviceId,
    );
  }

  Future<void> _publishGrillCmd(Map<String, dynamic> fields) async {
    _requireCommandTarget();
    final link = _grillMqtt;
    if (link == null || !link.isConnected) {
      throw StateError('Controller is not connected');
    }
    await link.publishCmd(fields);
  }

  Map<String, dynamic>? _splitStatusSnapshot() => null;

  void _onSplitCmdResult(Map<String, dynamic> j) {
    final id = j['cmd_id'];
    final got = id is num ? id.toInt() : int.tryParse('$id');
    if (got == null || got != _splitCmdId) return;
    final okRaw = j['ok'];
    final ok = okRaw == true ||
        okRaw == 1 ||
        okRaw == 'true' ||
        okRaw == '1';
    final reason = j['reason']?.toString().trim() ?? '';
    LinkTrace.instance.path(
      ok
          ? 'split cmd ack cmd_id=$got ok'
          : 'split cmd nak cmd_id=$got reason=$reason',
    );
    _finishSplitWait(ok ? null : (reason.isEmpty ? 'nak' : reason));
  }

  /// STATUS echo before `{kind:cmd}` — match sent fields, then cook ack shape.
  bool _splitStatusConfirmsCommand(
    Map<String, dynamic> fields,
    Map<String, dynamic> live,
  ) {
    if (_statusReflectsSplitCommand(fields, live)) return true;
    if (_statusReflectsSplitCommand(_cookAckWant(fields), live)) return true;
    final mode = fields['cook_mode'];
    if (mode is String &&
        (mode == 'Heat' || mode == 'Smoke') &&
        !fields.containsKey('go') &&
        live['cook_mode']?.toString() == mode) {
      return true;
    }
    if (fields['go'] == false) {
      if (_liveBoolField(live, 'go') == false) return true;
      if (live['cook_mode']?.toString() == 'Off') return true;
    }
    if (fields['cook_mode']?.toString() == 'Off') {
      if (live['cook_mode']?.toString() == 'Off') return true;
      if (_liveBoolField(live, 'go') == false) return true;
    }
    return false;
  }

  /// The controller already published the new cook state. That is confirmation
  /// when the separate ack frame is still behind the status stream.
  void _maybeCompleteSplitFromStatus(Map<String, dynamic> live) {
    final fields = _splitCmdFields;
    final wait = _splitCmdWait;
    if (fields == null || wait == null || wait.isCompleted) return;
    if (!_splitStatusConfirmsCommand(fields, live)) return;
    LinkTrace.instance.path('split cmd confirmed from status');
    _finishSplitWait(null);
  }

  void _finishSplitWait(String? reason) {
    final wait = _splitCmdWait;
    if (wait == null || wait.isCompleted) return;
    _splitCmdWait = null;
    _splitCmdFields = null;
    wait.complete(reason);
  }

  bool _statusReflectsSplitCommand(
    Map<String, dynamic> fields,
    Map<String, dynamic> live,
  ) {
    var checked = false;
    for (final e in fields.entries) {
      if (e.key == 'cmd_id') continue;
      switch (e.key) {
        case 'cook_mode':
          checked = true;
          if (live['cook_mode']?.toString() != e.value.toString()) return false;
          if (e.value == 'Off' && _liveBoolField(live, 'go') == true) return false;
          break;
        case 'go':
          checked = true;
          final go = _liveBoolField(live, 'go');
          if (go == null || go != (e.value == true)) return false;
          break;
        case 'setpoint_f':
          checked = true;
          final want = e.value is num
              ? (e.value as num).toDouble()
              : double.tryParse('${e.value}');
          final raw = live['setpoint_f'];
          final got = raw is num ? raw.toDouble() : double.tryParse('$raw');
          if (want == null || got == null || (want - got).abs() > 0.6) {
            return false;
          }
          break;
        case 'p_level':
          checked = true;
          if (live['p_level']?.toString() != e.value.toString()) return false;
          break;
        case 'manual_auger':
          checked = true;
          final on = _liveBoolField(live, 'auger_on') ??
              _liveBoolField(live, 'manual_auger');
          if (on != (e.value == true)) return false;
          break;
        case 'manual_hotrod':
          checked = true;
          final on = _liveBoolField(live, 'hotrod_on') ??
              _liveBoolField(live, 'manual_hotrod');
          if (on != (e.value == true)) return false;
          break;
        case 'fan_on':
          checked = true;
          if (_liveBoolField(live, 'fan_on') != (e.value == true)) return false;
          break;
        case 'firepot_tc':
          checked = true;
          if (_liveBoolField(live, 'firepot_tc') != (e.value == true)) {
            return false;
          }
          break;
        case 'name':
        case 'a':
        case 'b':
        case 'c':
          if (fields.containsKey('meat_probe_curve')) break;
          break;
        case 'meat_probe_curve':
          checked = true;
          if (!meatProbeCurveCommandMatches(fields, live)) return false;
          break;
        case 'meat_probe_on':
        case 'meat_probe_cal_f':
        case 'meat_probe_profile':
          checked = true;
          final idxRaw = fields['meat_probe'];
          final idx = idxRaw is num ? idxRaw.toInt() - 1 : -1;
          final arr = live[e.key == 'meat_probe_on'
              ? 'meat_probe_en'
              : e.key];
          if (arr is! List || idx < 0 || idx >= arr.length) return false;
          final got = arr[idx];
          if (e.key == 'meat_probe_on') {
            final on = got == true || got == 1 || got == '1';
            if (on != (e.value == true)) return false;
          } else {
            final want = e.value is num
                ? (e.value as num).toDouble()
                : double.tryParse('${e.value}');
            final g = got is num ? got.toDouble() : double.tryParse('$got');
            if (want == null || g == null || (want - g).abs() > 0.6) {
              return false;
            }
          }
          break;
        default:
          break;
      }
    }
    return checked;
  }

  String _splitFailUserText(String reason) {
    final r = reason.trim().toLowerCase();
    if (r == 'invalid') return 'Controller rejected the command';
    if (r == 'unsafe') return "Controller didn't confirm (cook is on)";
    if (r == 'no-ack') return "Controller didn't confirm (no ack)";
    if (r == 'link-down') return "Controller didn't confirm (link down)";
    if (r == 'timeout') return "Controller didn't confirm (timeout)";
    if (r == 'nak') return "Controller didn't confirm (rejected)";
    if (reason.trim() == 'Firepot sensor fault') return 'Firepot sensor fault';
    return "Controller didn't confirm ($r)";
  }

  void _revertSplitCook(String reason) {
    _restoreCookBaseline();
    _dropCookHold();
    var next = state.value;
    final text = _splitFailUserText(reason);
    _splitFailMsg = text;
    _splitFailUntil = DateTime.now().add(const Duration(seconds: 3));
    state.value = next.copyWith(statusMsg: text);
  }

  /// After Online portal sign-in or account change (home cloud badge).
  /// Pull grill entities (incl. Cloud MQTT Linked) after portal sign-in.
  Future<void> refreshGrillCloudLinkState() => _refreshCookSnapshot();

  Future<void> refreshPortalLinkFlags() async {
    final email = (await AppSetupStore.loadPortalEmail())?.trim() ?? '';
    _portalEmailConfigured = email.isNotEmpty;
    _publishLinkPaths();
    if (_portalEmailConfigured) {
      schedulePortalVersionCheckIfReady();
    }
  }

  /// RSSI hysteresis for BLE as the data path (5-pot policy).
  Future<void> _updateBleLatch() async {
    if (!_ble.isConnected) return;
    if (_phoneWifiDown && commandPath.value.useBleForLocal) {
      _bleWeakReads = 0;
      if (!_bleActive) {
        _bleActive = true;
        LinkTrace.instance.path('Phone Wi-Fi off: BLE is the data path');
      }
      return;
    }
    final rssi = await _ble.refreshRssi();
    if (rssi == null || _disposed) return;
    if (_bleActive) {
      _bleWeakReads = PhoneLinkPolicy.rssiTooWeak(rssi) ? _bleWeakReads + 1 : 0;
      if (_bleWeakReads >= 2) {
        _bleActive = false;
        _bleStrongReads = 0;
        LinkTrace.instance.path('BLE weak ($rssi dBm): data path leaves BLE');
      }
    } else {
      _bleStrongReads =
          PhoneLinkPolicy.rssiStrongEnough(rssi) ? _bleStrongReads + 1 : 0;
      if (_bleStrongReads >= 3) {
        _bleActive = true;
        _bleWeakReads = 0;
        LinkTrace.instance.path('BLE strong ($rssi dBm): BLE is the data path');
      }
    }
  }

  /// Hold the cook GATT while Bluetooth when Wi-Fi is down is on.
  /// Wi-Fi still carries the cook until the phone radio is down. The link is
  /// already up, so that drop can move over without a scan.
  Future<void> _maybeAutoBle() async {
    if (_disposed || !_keepAlive || _bleAutoBusy) return;
    if (BleProvisionClient.setupOwns) return;
    if (!commandPath.value.useBleForLocal) return;
    if (_ble.isConnected) {
      if (_phoneWifiDown) {
        await _updateBleLatch();
        if (_bleSecure && state.value.activePath != 'ble') {
          _markBluetoothLive();
        }
      }
      return;
    }
    if (_bleSecureFailed) return;
    if (!_phoneBleAdapterOn) return;
    final now = DateTime.now();
    final next = _bleAutoNextAt;
    if (next != null && now.isBefore(next)) return;
    if (FlutterBluePlus.isScanningNow) return;
    _bleAutoBusy = true;
    // Wi-Fi down: bring the cook link back in a few seconds. Wi-Fi up: the
    // standby link is already held, so a miss waits longer.
    _bleAutoNextAt = now.add(
      _phoneWifiDown
          ? const Duration(seconds: 3)
          : state.value.cloudViewLive
              ? PhoneLinkPolicy.cloudViewRetestEvery
              : const Duration(seconds: 30),
    );
    try {
      _ble.onStatusCsv = _onBleStatusCsv;
      _ble.onCookAlert = _onCookAlert;
      _ble.onLinkDown = _onBleLinkDown;
      _ble.onBrokerIp = _onBrokerIp;
      final devices = await _ble.scanNearby(timeout: const Duration(seconds: 4));
      final near = devices.where((d) => d.isChainsmoker).toList();
      if (near.isEmpty || _disposed || _ble.isConnected) return;
      final picked = await _pickBleForActiveUnit(near);
      if (picked == null) return;
      _bleName = await _ble.connectTo(
        picked.device,
        scanAdvertName: picked.name,
        scanRssi: picked.rssi,
      );
      await _secureCookBle(picked.name);
      if (!_bleSecure) return;
      if (_mqttNeedsBleRepair || !(_grillMqtt?.hasCredentials ?? false)) {
        unawaited(syncLocalMqttFromBle());
      }
      if (_phoneWifiDown) {
        _bleActive = true;
        unawaited(_ble.setStandbyDuty(fast: true));
        _markBluetoothLive();
        LinkTrace.instance.path('Phone Wi-Fi off: BLE is the data path');
      } else {
        unawaited(_ble.setStandbyDuty(fast: false));
        LinkTrace.instance.path(
          'BLE standby up ($_bleName ${picked.rssi} dBm): cook stays on Wi-Fi',
        );
      }
    } catch (e) {
      LinkTrace.instance.ble('auto BLE: $e');
    } finally {
      _bleAutoBusy = false;
      _publishLinkPaths();
    }
  }

  /// Grill LAN address for the LAN path. Never a tailnet address.
  Future<String?> _lanTargetIp() async {
    bool lan(String? v) =>
        v != null && LanHost.isIpv4(v.trim()) && !TailnetHost.isTailnetIpv4(v.trim());
    if (lan(_manualIp)) return _manualIp.trim();
    final last = await AppSetupStore.loadLastLanIpForActiveDevice();
    if (lan(last)) return last!.trim();
    if (lan(state.value.wifiIp)) return state.value.wifiIp.trim();
    if (lan(_writeHost)) return _writeHost.trim();
    final name = _host.trim().isNotEmpty ? _host.trim() : state.value.lanHostname;
    if (name.isEmpty || TailnetHost.isTailnetIpv4(name) || LanHost.isIpv4(name)) {
      return null;
    }
    try {
      final addrs = await InternetAddress.lookup(name)
          .timeout(const Duration(seconds: 2));
      for (final a in addrs) {
        if (a.type == InternetAddressType.IPv4 && lan(a.address)) return a.address;
      }
    } catch (_) {}
    return null;
  }

  static Future<bool> _tcpProbe(String host, int port) async {
    if (port == GrillMqtt.port) {
      return ControllerLanProbe.tcpReachable(
        host,
        timeout: const Duration(milliseconds: 1500),
      );
    }
    try {
      final sock = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 1500),
      );
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Standby LAN check, and the switch back from VPN to home LAN: one passing
  /// probe on Wi-Fi switches promptly (make-before-break). Only a failed LAN
  /// attempt (or a quiet home broker) holds off retries for 60 s.
  Future<void> _maybeLanProbe() async {
    if (_disposed || !_keepAlive || _lanSwitchBusy || _vpnMove) return;
    if (!_phoneLanWifiActive) {
      _lanProbeStreak = 0;
      _lanProbeOkAt = null;
      return;
    }
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    final onVpn = _mqttLive && TailnetHost.isTailnetIpv4(bound);
    final onLan = _mqttLive && bound.isNotEmpty && !onVpn;
    if (onLan) {
      _lanProbeStreak = 0;
      return;
    }
    final now = DateTime.now();
    final next = _lanProbeNextAt;
    if (next != null && now.isBefore(next)) return;
    _lanProbeNextAt = now.add(Duration(seconds: onVpn ? 5 : 10));
    final lan = await _lanTargetIp();
    if (lan == null || _disposed) return;
    final ok = await _tcpProbe(lan, GrillMqtt.port);
    if (!ok) {
      if (_lanProbeStreak > 0 || _lanProbeOkAt != null) {
        LinkTrace.instance.path('home LAN broker $lan not answering');
      }
      _lanProbeStreak = 0;
      _lanProbeOkAt = null;
      _publishLinkPaths();
      return;
    }
    _lanProbeOkAt = DateTime.now();
    _lanProbeStreak++;
    _publishLinkPaths();
    if (!onVpn) return;
    final cool = _lanReturnCooldownUntil;
    if (cool != null && now.isBefore(cool)) return;
    await _switchVpnToLan(lan);
  }

  /// Make-before-break: open LAN MQTT, then close the VPN session (2 slots for <1 s).
  Future<void> _switchVpnToLan(String lan) async {
    if (_lanSwitchBusy || _disposed) return;
    _lanSwitchBusy = true;
    LinkTrace.instance.path('home LAN broker $lan reachable: cook MQTT VPN -> LAN');
    final next = _newGrillMqtt();
    final phoneClientId = await AppSetupStore.lanMqttClientId();
    next.bindClientId(phoneClientId);
    try {
      await next.connect(
        lan,
        socketTimeout: const Duration(seconds: 4),
        connackTimeout: const Duration(seconds: 5),
      );
      if (_disposed || !next.isConnected) {
        throw Exception('LAN session did not come up');
      }
      final old = _grillMqtt;
      _grillMqtt = next;
      await old?.close();
      await _rememberBrokerIp(lan);
      _lanProbeStreak = 0;
      _markBrokerPath(lan);
    } catch (e) {
      await next.close();
      _lanReturnCooldownUntil = DateTime.now().add(const Duration(seconds: 60));
      LinkTrace.instance.path('LAN switch failed ($e): staying on VPN, retry in 60 s');
    } finally {
      _lanSwitchBusy = false;
      _publishLinkPaths();
    }
  }

  bool _linkLabelMentionsDisabledRadio(String label) {
    final t = label.trim();
    if (!_phoneLanWifiActive &&
        (t == wifiConnectingLabel ||
            t == wifiReconnectingLabel ||
            t.startsWith('Reconnecting to ') ||
            t.startsWith('Waiting for controller on Wi-Fi') ||
            t.startsWith('Wi-Fi'))) {
      return true;
    }
    if (!_phoneBleAdapterOn &&
        (t == 'Bluetooth' || t.startsWith('Bluetooth'))) {
      return true;
    }
    return false;
  }

  String _offlineLinkLabel() {
    if (_mqttLive) {
      final b = _grillMqtt?.boundHost.trim() ?? '';
      if (TailnetHost.isTailnetIpv4(b)) return 'VPN';
      if (LanHost.isIpv4(b)) return 'Wi-Fi';
    }
    final cur = state.value.linkLabel.trim();
    if (cur == smokerNotRespondingLabel) return smokerNotRespondingLabel;
    if (cur.isNotEmpty &&
        isAutoConnecting(state.value) &&
        !_linkLabelMentionsDisabledRadio(cur)) {
      if (_linkLabelIsVpnAttempt(cur) && !_remoteVpnCommandsOn()) {
        return remoteVpnCommandsOffLabel;
      }
      return cur;
    }
    if (_phoneLanWifiActive) {
      return _wifiEverConnected ? wifiReconnectingLabel : wifiConnectingLabel;
    }
    if (!_remoteVpnCommandsOn()) {
      return remoteVpnCommandsOffLabel;
    }
    if (cur == noValidRemoteLabel || _linkLabelIsVpnAttempt(cur)) {
      return cur;
    }
    return cellularVpnConnectingLabel;
  }

  /// Banner copy when [DeviceState.connected] is false.
  String get connectionBannerMessage {
    if (_firmwareLinkChromeQuiet) return '';
    if (_demoPaused) return '';
    if (state.value.cloudViewLive) return '';
    if (controllerIdentityMismatch) {
      final live = liveMqttDeviceId;
      final want = _activeControllerDeviceId.trim();
      if (live.isNotEmpty && want.isNotEmpty) {
        return 'Live controller $live does not match selected $want. Reconnect or pick the other unit.';
      }
      return 'Live controller does not match the selected unit.';
    }
    if (grillMqttLive || splitLanLive) return '';
    if (!_remoteVpnCommandsOn() &&
        !_phoneLanWifiActive &&
        !_bleLinkLive &&
        !state.value.pathHandover) {
      return '';
    }
    final label = state.value.linkLabel.trim();
    if (label == 'Controller host not configured') {
      return 'Controller host not configured — set up Wi-Fi in Settings.';
    }
    if (label == remoteUnavailableLabel) {
      return remoteUnavailableLabel;
    }
    if (label == remoteVpnCommandsOffLabel) {
      return '';
    }
    if (_linkLabelMentionsDisabledRadio(label)) {
      return _offlineLinkLabel();
    }
    if (_linkLabelIsVpnAttempt(label)) {
      if (!_remoteVpnCommandsOn()) {
        return '';
      }
      return label;
    }
    if (isAutoConnecting(state.value) && label.isNotEmpty) {
      if (!_remoteVpnCommandsOn() &&
          !_phoneLanWifiActive &&
          !_linkLabelMentionsDisabledRadio(label)) {
        return '';
      }
      return label;
    }
    final offline = _offlineLinkLabel();
    if (offline == remoteVpnCommandsOffLabel) return '';
    return offline;
  }

  /// Phone-saved LAN hostname (BLE pairing), even when not connected yet.
  Future<String?> restoreConfiguredHost() async {
    final saved = await AppSetupStore.loadTrustedHost();
    if (saved == null || saved.trim().isEmpty) {
      _host = '';
      _savedLanHost = '';
      return null;
    }
    _savedLanHost = _canonicalHostFromPrefs(saved);
    _host = LanHost.normalizeDisplay(saved) ?? saved.trim();
    final manual = await AppSetupStore.loadManualLanIp();
    if (manual != null && LanHost.isIpv4(manual)) {
      _manualIp = manual;
      _writeHost = manual;
    }
    _wifiEverConnected = await AppSetupStore.loadWifiEverConnected();
    await _refreshHaStatusPolicy();
    await _refreshPhoneSetupLatch();
    if (!state.value.connected) {
      final label = state.value.linkLabel.trim();
      if (label != smokerNotRespondingLabel) {
        final hostBase = LanHost.stripLocalSuffix(_host);
        if (label.isEmpty ||
            label == _host ||
            label == hostBase ||
            LanHost.isMacUnitHost(hostBase)) {
          state.value = state.value.copyWith(linkLabel: wifiConnectingLabel);
        }
      }
    }
    return _host;
  }

  Future<void> _refreshHaStatusPolicy() async {
    final base = await AppSetupStore.loadHomeAssistantBaseUrl();
    _haStatusChecksEnabled = base != null && base.trim().isNotEmpty;
  }

  static bool _isHaLinkStatusLine(String text) {
    final t = text.trim();
    return t.startsWith('HA:') ||
        t.startsWith('HA+MQTT:') ||
        t.startsWith('HA ') ||
        t.contains('HA: reconnect');
  }

  String _grillStatusForPhone(
    String? fromGrill,
    String previous, {
    Map<String, dynamic>? live,
  }) {
    final raw = (fromGrill ?? '').trim();
    if (raw.isEmpty) return previous;
    final t = live != null
        ? GrillLiveStatus.phoneStatusFromLive(
            raw,
            live: live,
            previous: previous,
          )
        : raw;
    if (!_haStatusChecksEnabled && _isHaLinkStatusLine(t)) {
      return previous;
    }
    return _polishPanelStatusEcho(t);
  }

  String _statusLineFromLiveSnap(Map<String, dynamic> snap, {String fallback = ''}) {
    final st = snap['status'] ?? snap['status_msg'];
    if (st is! String || st.trim().isEmpty) return fallback;
    return _grillStatusForPhone(st, fallback, live: snap);
  }

  bool _suppressPairingReadyEcho() {
    return state.value.grillBlePaired == true || _phoneBleSetupComplete;
  }

  /// Hide transient boot "Ready for BT Pairing" after the phone already paired.
  String _polishPanelStatusEcho(String msg) {
    final t = msg.trim();
    if (t.isEmpty) return t;
    if (GrillBleTrust.isPairingReadyLine(t) && _suppressPairingReadyEcho()) {
      if (_lastPanelStatusEcho.isNotEmpty &&
          !GrillBleTrust.isPairingReadyLine(_lastPanelStatusEcho)) {
        return _lastPanelStatusEcho;
      }
      if (_phoneLanWifiActive) return 'Wi-Fi connecting…';
      return 'Connecting…';
    }
    if (!GrillBleTrust.isPairingReadyLine(t)) {
      _lastPanelStatusEcho = t;
    }
    return t;
  }

  Future<void> _refreshPhoneSetupLatch() async {
    _phoneBleSetupComplete = await AppSetupStore.hasBleVerifiedHost();
  }

  Uri _entityUri(String domain, String name, [String? action]) {
    final encodedName = Uri.encodeComponent(name);
    final path = action == null
        ? '/$domain/$encodedName'
        : '/$domain/$encodedName/$action';
    return Uri.parse('$baseUrl$path');
  }

  /// Access point just sent over Bluetooth. Live IP fills in after Wi-Fi joins.
  void noteProvisionedWifi(String ssid) {
    final name = ssid.trim();
    if (name.isEmpty) return;
    state.value = state.value.copyWith(
      grillWifiStaUp: true,
      wifiSsid: name,
    );
  }

  /// Bonjour TXT from [WifiSmokerDiscovery] when the radio advertises split MCU.
  void applyTwoCpuDiscovery({required bool splitMcu}) {
    _splitMcuBonjour = splitMcu;
  }

  bool get _splitUnit =>
      _splitMcuBonjour ||
      LanHost.isSplitRadioId(_host) ||
      (_activeControllerDeviceId.isNotEmpty &&
          LanHost.isSplitRadioId(_activeControllerDeviceId));

  /// Home Wi-Fi cook path is the MQTT session on the radio.
  bool get splitLanLive => _splitUnit && _mqttLive;

  Future<void> connect({required String host, int port = 80}) async {
    final h = LanHost.httpHost(host.trim());
    if (h.isEmpty) {
      throw ArgumentError('LAN hostname is required (use Bluetooth setup first).');
    }
    if (!TailnetHost.isTailnetIpv4(h)) {
      await TailscalePlatform.primeLocalNetwork();
    }
    if (!TailnetHost.isTailnetIpv4(h) && !await PhoneWifiInfo.hasLanWifiIpv4()) {
      throw StateError('Phone is on cellular: LAN target $h skipped (VPN path uses the grill tailnet IP)');
    }
    _host = h;
    _writeHost = LanHost.isIpv4(h) ? h : '';
    _port = port;
    final splitHost = _splitUnit || LanHost.isSplitUnitHost(h);
    if (!splitHost && _mqttLive) {
      final bound = _grillMqtt?.boundHost ?? '';
      if (_brokerMatchesTarget(bound, h)) {
        _markBrokerPath(bound.isNotEmpty ? bound : h);
        startBackgroundReconnect();
        return;
      }
    }
    if (!splitHost && _mqttOpen != null) {
      try {
        await _mqttOpen;
      } catch (_) {}
      if (_mqttLive && _brokerMatchesTarget(_grillMqtt?.boundHost ?? '', h)) {
        _markBrokerPath(_grillMqtt!.boundHost);
        startBackgroundReconnect();
        return;
      }
    }
    await _closeGrillMqttSession();
    state.value = state.value.copyWith(
      waitingSmokerAck: false,
      linkLabel: 'Connecting…',
      connected: false,
    );
    _kickPhoneTunnel();
    try {
      await _openGrillMqtt();
      if (_disposed || !_mqttLive) {
        throw Exception('Controller MQTT is not connected');
      }
      final viaTailnet = TailnetHost.isTailnetIpv4(_grillMqtt?.boundHost ?? '');
      final savedDisplay = LanHost.normalizeDisplay(_host) ?? _host;
      if (!viaTailnet) {
        if (!LanHost.isIpv4(savedDisplay) &&
            await AppSetupStore.hasBleVerifiedHost()) {
          await AppSetupStore.saveHostFromBle(savedDisplay);
          _savedLanHost = savedDisplay;
        }
        await _markWifiEverConnected();
      }
      _markBrokerPath(_grillMqtt?.boundHost ?? _host);
      startBackgroundReconnect();
    } catch (e) {
      _markDisconnectedReconnecting();
      rethrow;
    }
  }

  Future<void> _markWifiEverConnected() async {
    _wifiEverConnected = true;
    await AppSetupStore.saveWifiEverConnected();
  }

  void _markDisconnectedReconnecting() {
    if (state.value.connected || _mqttLive) return;
    final wrongUntil = _wrongUnitMqttUntil;
    if (wrongUntil != null && DateTime.now().isBefore(wrongUntil)) {
      return;
    }
    if (state.value.linkLabel.trim() == smokerNotRespondingLabel) return;
    final linkLabel = _offlineLinkLabel();
    final cur = state.value;
    if (cur.linkLabel == linkLabel && !cur.connected) return;
    state.value = cur.copyWith(
      connected: false,
      linkLabel: linkLabel,
    );
  }

  bool _brokerMatchesTarget(String bound, String target) {
    final b = bound.trim();
    final t = target.trim();
    final bn = LanHost.stripLocalSuffix(b).toLowerCase();
    final tn = LanHost.stripLocalSuffix(t).toLowerCase();
    if (bn.isEmpty || tn.isEmpty) return false;
    if (bn == tn) return true;
    if (LanHost.isIpv4(b) && LanHost.isIpv4(t)) return b == t;
    if (LanHost.isIpv4(b) &&
        !TailnetHost.isTailnetIpv4(b) &&
        !LanHost.isIpv4(t)) {
      final multi = ControllerRegistry.instance.profiles.length > 1;
      if (!multi) return true;
      final active = _activeControllerDeviceId.trim();
      if (active.isNotEmpty && LanHost.deviceIdsMatch(t, active)) {
        return true;
      }
      final host = _host.trim();
      if (host.isNotEmpty && LanHost.deviceIdsMatch(t, host)) {
        return true;
      }
      return false;
    }
    return false;
  }

  /// After the panel Allow, open the cook screen on the controller's MQTT data.
  Future<void> showLiveFromMqtt(String host) async {
    final saved = LanHost.normalizeDisplay(host) ?? host.trim();
    if (saved.isNotEmpty) {
      _host = saved;
    }
    await _ensureGrillMqtt();
    if (_disposed) return;
    if (_mqttLive) {
      _markBrokerPath(_grillMqtt?.boundHost ?? _host);
    } else {
      showWifiConnecting();
    }
    startBackgroundReconnect();
    unawaited(connectWithRetry(
      host: _host,
      maxAttempts: 30,
      delay: const Duration(seconds: 2),
    ));
  }

  /// First join after Bluetooth setup. Not a reconnect.
  void showWifiConnecting() {
    if (_firmwareLinkChromeQuiet) return;
    final linkLabel = _phoneLanWifiActive
        ? (_wifiEverConnected ? wifiReconnectingLabel : wifiConnectingLabel)
        : _cellularOfflineLinkLabel();
    final cur = state.value;
    if (!cur.connected &&
        cur.linkLabel == linkLabel &&
        cur.statusMsg == linkLabel) {
      return;
    }
    state.value = cur.copyWith(
      connected: false,
      linkLabel: linkLabel,
      statusMsg: linkLabel,
    );
  }

  Future<bool>? _connectRetryInFlight;
  Future<void>? _persistentReconnect;
  bool _cancelRetry = false;

  /// Stop an in-flight [connectWithRetry] loop (Cancel on the startup screen).
  void cancelConnectRetry() {
    _cancelRetry = true;
  }

  /// Demo cook is active: no LAN/BLE/VPN reconnect attempts until cleared.
  void setDemoPaused(bool paused) {
    if (_demoPaused == paused) return;
    _demoPaused = paused;
    if (paused) _clockSyncArmed = false;
    if (!paused) return;
    cancelConnectRetry();
    stopBackgroundReconnect();
    unawaited(_applyDemoPause());
  }

  Future<void> _applyDemoPause() async {
    await disconnect(clearState: false);
    if (_disposed || !_demoPaused) return;
    state.value = state.value.copyWith(
      connected: false,
      linkLabel: '',
      mqttBrokerHost: '',
      pathHandover: false,
    );
    unawaited(_emitPathStatusLog());
    _publishLinkPaths();
  }

  /// LAN connect with backoff (after BLE Wi-Fi apply or app launch).
  Future<bool> connectWithRetry({
    required String host,
    int port = 80,
    int maxAttempts = 25,
    Duration delay = const Duration(seconds: 3),
    Duration initialDelay = Duration.zero,
    bool freshLanResolve = false,
  }) async {
    if (_demoPaused) return false;
    if (_connectRetryInFlight != null) {
      return _connectRetryInFlight!;
    }
    _cancelRetry = false;
    await TailscalePlatform.primeLocalNetwork();
    final job = _connectWithRetry(
      host: host,
      port: port,
      maxAttempts: maxAttempts,
      delay: delay,
      initialDelay: initialDelay,
      freshLanResolve: freshLanResolve,
    );
    _connectRetryInFlight = job;
    try {
      return await job;
    } finally {
      _connectRetryInFlight = null;
    }
  }

  Future<bool> _sleepOrCancelled(Duration delay) async {
    const slice = Duration(milliseconds: 100);
    var remaining = delay;
    while (remaining > Duration.zero) {
      if (_disposed || _cancelRetry || _demoPaused) return true;
      final step = remaining < slice ? remaining : slice;
      await Future<void>.delayed(step);
      remaining -= step;
    }
    return _disposed || _cancelRetry || _demoPaused;
  }

  Future<bool> _tryPairedLanPaths({
    required String host,
    required int port,
    required int maxAttempts,
    required Duration delay,
    bool freshLanResolve = false,
  }) async {
    if (await _connectActiveLanIpv4IfKnown()) return true;
    if (await _openSavedLanMqtt()) return true;
    final lastIp = await _lastLanIpForConnect(
      host,
      ignoreStoredLanIp: freshLanResolve,
    );
    // After the first resolve, dial the stored IPv4 only. mDNS runs inside
    // _openGrillMqtt when that dial fails.
    final candidates = !freshLanResolve &&
            lastIp != null &&
            LanHost.isIpv4(lastIp)
        ? <String>[lastIp]
        : LanHost.connectCandidates(
            savedHost: host,
            lastLanIp: lastIp,
            hostnameBeforeStoredIp: freshLanResolve,
          );
    if (candidates.isEmpty) return false;
    return _connectCandidateLoop(
      candidates: candidates,
      port: port,
      maxAttempts: maxAttempts,
      delay: delay,
      connectingLabel: (target, attempt) => attempt == 0
          ? 'Connecting to $target…'
          : 'Waiting for controller on Wi-Fi…',
      failureLabel: 'Could not reach controller',
    );
  }

  Future<bool> _tryPairedBlePath() async {
    if (_splitUnit && !commandPath.value.useBleForLocal) return false;
    // Phone Wi-Fi is up. A failed MQTT dial must not start a new pairing.
    if (!_phoneWifiDown) return false;
    if (!_phoneBleAdapterOn) return false;
    if (!await _tryBlePrimary()) return false;
    if (!_splitUnit) {
      await _ensureGrillMqtt();
    }
    if (_mqttLive) return true;
    if (commandPath.value.useBleForLocal && _bleLinkLive) return true;
    return false;
  }

  void _applyPairedConnectExhausted() {
    if (_disposed || _cancelRetry) return;
    if (_grillSnapshotTrusted) return;
    // Cloud view is showing the cook. A failed dial does not blank it.
    if (state.value.cloudViewLive) return;
    // The phone is still joining Wi-Fi. The reconnect loop dials again.
    if (_phoneWifiRejoining) return;
    resetGrillDisplayForLaunch();
    if (!_remoteVpnCommandsOn()) {
      state.value = state.value.copyWith(
        connected: false,
        linkLabel: smokerNotRespondingLabel,
        statusMsg: smokerNotRespondingLabel,
        activePath: '',
        activeTarget: '',
        mqttBrokerHost: '',
      );
      _publishLinkPaths();
    }
  }

  Future<bool> _connectWithRetry({
    required String host,
    required int port,
    required int maxAttempts,
    required Duration delay,
    required Duration initialDelay,
    bool freshLanResolve = false,
  }) async {
    if (initialDelay > Duration.zero) {
      if (await _sleepOrCancelled(initialDelay)) return false;
    }
    if (freshLanResolve) {
      _writeHost = '';
      if (!_mqttLive) {
        state.value = state.value.copyWith(wifiIp: '');
      }
    }
    host = await _preferGrillTruthOverStaleSavedHost(host);
    if (_splitUnit ||
        LanHost.isSplitRadioId(host) ||
        LanHost.isSplitUnitHost(host) ||
        Cs1PotBle.isSplitHost(host)) {
      applyTwoCpuDiscovery(splitMcu: true);
      _splitMcuBonjour = true;
      final splitTarget = LanHost.httpHost(host.trim());
      if (splitTarget.isNotEmpty) {
        _host = splitTarget;
        if (LanHost.isIpv4(splitTarget)) {
          _writeHost = splitTarget;
        }
      }
    }
    await _refreshPhoneRadios();
    if (!_phoneLanWifiActive) {
      // Phone Wi-Fi can return while these tries run. The tries then stop:
      // painting "not responding" over a live Wi-Fi session made the badge
      // flap every 2 s until the tries ran out.
      var wifiBack = false;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        if (_disposed || _cancelRetry) return false;
        if (attempt > 0) {
          if (await _sleepOrCancelled(delay)) return false;
          await _refreshPhoneRadios();
        }
        if (_mqttLive && !_phoneWifiDown) return true;
        if (_phoneLanWifiActive) {
          wifiBack = true;
          break;
        }
        if (await _tryPairedBlePath()) return true;
        if (_remoteVpnCommandsOn() && await _openTailnetMqtt()) {
          return true;
        }
        if (_mqttLive && !_phoneWifiDown) return true;
        if (_phoneLanWifiActive) {
          wifiBack = true;
          break;
        }
        if (!_disposed && !_cancelRetry) {
          state.value = state.value.copyWith(
            connected: false,
            linkLabel: _remoteVpnCommandsOn()
                ? _cellularOfflineLinkLabel()
                : smokerNotRespondingLabel,
            statusMsg: _remoteVpnCommandsOn()
                ? ''
                : smokerNotRespondingLabel,
          );
        }
      }
      if (!wifiBack) {
        _applyPairedConnectExhausted();
        return false;
      }
    }
    if (_mqttLive && !_phoneWifiDown) return true;
    if (await _tryPairedLanPaths(
      host: host,
      port: port,
      maxAttempts: maxAttempts,
      delay: delay,
      freshLanResolve: freshLanResolve,
    )) {
      return true;
    }
    if (_disposed || _cancelRetry) return false;
    if (await _tryPairedBlePath()) return true;
    if (_disposed || _cancelRetry) return false;
    if (await _tryTailnetConnect(port: port)) return true;
    if (_disposed || _cancelRetry) return false;
    _applyPairedConnectExhausted();
    return false;
  }

  Future<bool> _connectCandidateLoop({
    required List<String> candidates,
    required int port,
    required int maxAttempts,
    required Duration delay,
    required String Function(String target, int attempt) connectingLabel,
    required String failureLabel,
  }) async {
    if (candidates.isEmpty) return false;
    final attemptsPerHost =
        (maxAttempts / candidates.length).ceil().clamp(1, maxAttempts);
    for (final target in candidates) {
      for (var attempt = 0; attempt < attemptsPerHost; attempt++) {
        if (_disposed || _cancelRetry) return false;
        if (!TailnetHost.isTailnetIpv4(target) &&
            !await PhoneWifiInfo.hasLanWifiIpv4()) {
          LinkTrace.instance.path('skip LAN $target: phone is on cellular');
          return false;
        }
        state.value = state.value.copyWith(
          connected: false,
          linkLabel: connectingLabel(target, attempt),
        );
        try {
          await connect(host: target, port: port);
          if (_cancelRetry) {
            await disconnect();
            return false;
          }
          return true;
        } catch (_) {
          if (_disposed || _cancelRetry) return false;
          if (attempt >= attemptsPerHost - 1 && target == candidates.last) {
            state.value = state.value.copyWith(
              connected: false,
              linkLabel: failureLabel,
            );
            return false;
          }
          if (await _sleepOrCancelled(delay)) return false;
        }
      }
    }
    return false;
  }

  Future<bool> _tryTailnetConnect({required int port}) async {
    if (port <= 0) return false;
    return _openTailnetMqtt();
  }

  void _markBrokerPath(String broker) {
    if (_disposed) return;
    final vpn = TailnetHost.isTailnetIpv4(broker);
    ControllerRegistry.instance.noteLanMqttBroker(vpn ? null : broker);
    final prev = state.value.mqttBrokerHost.trim();
    _brokerSince = DateTime.now();
    if (vpn) {
      _lastLiveAt = null;
    } else if (broker.trim().isNotEmpty && broker.trim() != prev) {
      _lastLiveAt = null;
    }
    final cached = _grillMqtt?.live;
    if (cached != null && _liveJsonHasValidCookTelemetry(cached)) {
      _grillSnapshotTrusted = true;
      _lastLiveAt = DateTime.now();
    }
    final bleFirst = _bleLinkLive;
    var statusMsg = state.value.statusMsg;
    if (_mqttLive && !vpn) {
      final stale = statusMsg.trim();
      if (stale == wifiReconnectingLabel ||
          stale == wifiConnectingLabel ||
          stale.startsWith('Connecting to ') ||
          stale.startsWith('Reconnecting to ')) {
        statusMsg = '';
      }
      if (cached != null && _liveJsonHasValidCookTelemetry(cached)) {
        final st = cached['status'] ?? cached['status_msg'];
        if (st is String && st.trim().isNotEmpty) {
          statusMsg = _grillStatusForPhone(
            st,
            statusMsg,
            live: cached,
          );
        }
      } else if (statusMsg.trim().isEmpty) {
        statusMsg = controllerSyncingLabel;
      }
    }
    state.value = state.value.copyWith(
      connected: _mqttLive || bleFirst,
      tailnetLinked: vpn,
      linkLabel: bleFirst ? 'Bluetooth' : (vpn ? 'VPN' : 'Wi-Fi'),
      mqttBrokerHost: broker,
      wifiIp: vpn ? state.value.wifiIp : (LanHost.isIpv4(broker) ? broker : state.value.wifiIp),
      statusMsg: statusMsg,
    );
    _publishLinkPaths();
    unawaited(_emitPathStatusLog());
    if (!vpn) _scheduleNetworkRefresh(force: true);
    unawaited(_sendClockIfArmed());
  }

  /// Arm one clock send for this app open. A later reconnect while the app
  /// stays open does not send the clock again.
  void syncClockOnAppOpen() {
    if (_disposed || _demoPaused) return;
    _clockSyncArmed = true;
    unawaited(_sendClockIfArmed());
  }

  Future<void> _sendClockIfArmed() async {
    if (!_clockSyncArmed || _clockSyncSending || _disposed || _demoPaused) {
      return;
    }
    final link = _grillMqtt;
    if (link == null || !link.isConnected) return;
    final now = DateTime.now();
    final fields = <String, dynamic>{
      'time_unix': now.toUtc().millisecondsSinceEpoch ~/ 1000,
      'tz_off_min': now.timeZoneOffset.inMinutes,
    };
    final tz = state.value.tzId.trim();
    if (tz.isNotEmpty) fields['tz_id'] = tz;
    _clockSyncSending = true;
    _clockSyncArmed = false;
    try {
      await link.publishCmd(fields);
      LinkTrace.instance.mqtt(
        'clock ${fields['time_unix']} off ${fields['tz_off_min']}',
      );
    } catch (e) {
      _clockSyncArmed = true;
      LinkTrace.instance.mqtt('clock send failed: $e');
    } finally {
      _clockSyncSending = false;
    }
  }

  /// Human-readable PATH lines when Wi-Fi, MQTT broker, or link state changes.
  Future<void> _emitPathStatusLog() async {
    if (_disposed) return;
    final phoneWifi = await PhoneWifiInfo.hasLanWifiIpv4();
    final broker = (_grillMqtt?.boundHost ?? '').trim();
    final mqttLive = _mqttLive;
    final connected = state.value.connected;
    final tunnel = state.value.phoneTunnelUp;
    final label = state.value.linkLabel.trim();
    final silent = _lanBrokerSilent();
    final move = TailnetHost.shouldMoveToVpn(
      phoneHasWifi: phoneWifi,
      mqttLive: mqttLive,
      boundBroker: broker,
      lanBrokerSilent: silent,
    );
    final sig =
        'wifi=$phoneWifi|broker=$broker|live=$mqttLive|conn=$connected|tunnel=$tunnel|move=$move|silent=$silent|label=$label|split=$_splitUnit';
    if (sig == _lastPathLogSignature) return;
    _lastPathLogSignature = sig;

    final wifiLine =
        phoneWifi ? 'Phone Wi-Fi: on' : 'Phone Wi-Fi: off (cellular)';
    final String cookLine;
    String policyLine;
    if (!mqttLive) {
      cookLine = 'LAN MQTT: down';
    } else if (TailnetHost.isTailnetIpv4(broker)) {
      cookLine = 'LAN MQTT: tailnet $broker (live)';
    } else if (LanHost.isIpv4(broker)) {
      cookLine = 'LAN MQTT: LAN $broker (live)';
    } else if (broker.isNotEmpty) {
      cookLine = 'LAN MQTT: $broker (live)';
    } else {
      cookLine = 'LAN MQTT: up (broker unknown)';
    }
    if (!phoneWifi) {
      policyLine = 'Next: controller tailnet (no phone Wi-Fi)';
    } else if (move) {
      policyLine = silent
          ? 'Next: controller tailnet (home broker quiet)'
          : 'Next: controller tailnet (cellular rules)';
    } else {
      policyLine = 'Next: home LAN MQTT when available';
    }
    final uiLine = connected
        ? 'App link: connected ($label)'
        : 'App link: not connected ($label)';
    final tunnelLine =
        tunnel ? 'In-app phone VPN: up' : 'In-app phone VPN: down';
    LinkTrace.instance.path(
      '$wifiLine | $cookLine | $uiLine | $tunnelLine | $policyLine',
    );
  }

  /// Home broker with no fresh cst/live. The phone badge can still say Local.
  bool _lanBrokerSilent() {
    if (_bleLinkLive && _bleCsvFresh) return false;
    final bound = _grillMqtt?.boundHost ?? '';
    if (TailnetHost.isTailnetIpv4(bound)) return false;
    // Quiet = no live status for 20 s since the latest of: last live message,
    // this MQTT session's CONNACK, broker path change. A stale _lastLiveAt from
    // an earlier session must never mark a fresh LAN session quiet (that caused
    // "Switching to VPN…" right after every LAN connect on Wi-Fi).
    final now = DateTime.now();
    final session = _grillMqtt?.sessionSince;
    DateTime? ref = _brokerSince ?? session;
    final live = _lastLiveAt;
    if (live != null &&
        (ref == null ||
            (session != null && !live.isBefore(session)) ||
            session == null)) {
      if (ref == null || live.isAfter(ref)) ref = live;
    }
    if (ref == null) return false;
    // Grill publishes cst/live every 5 s (immediately on setting changes):
    // 20 s = 4 missed heartbeats.
    return now.difference(ref) > const Duration(seconds: 20);
  }

  Future<List<String>> _probeLocalSubscribeExtras() async {
    return _mqttExtraSubscribeTopics();
  }

  /// Per-controller telemetry topics (cst/live is subscribed in [GrillMqtt.connect]).
  Future<List<String>> _mqttExtraSubscribeTopics() async {
    final out = <String>[];
    void add(String raw) {
      final t = raw.trim();
      if (t.isEmpty || out.contains(t)) return;
      out.add(t);
    }

    void addForDeviceId(String? raw) {
      final id = LanHost.normalizeDeviceId(raw?.trim() ?? '') ??
          raw?.trim() ??
          '';
      if (id.isEmpty) return;
      add('smoker/$id/telemetry/live');
      add('smoker/$id/telemetry/probes/local');
    }

    addForDeviceId(_activeControllerDeviceId);
    await ControllerRegistry.instance.ensureLoaded();
    addForDeviceId(ControllerRegistry.instance.activeDeviceId);
    final prefs = await AppSetupStore.loadNetworkPrefs();
    addForDeviceId(prefs['mqttId']);
    return out;
  }

  DateTime? _homeMqttResubscribeAt;

  /// Home LAN MQTT is up but this session never got cst/live — resubscribe only.
  Future<void> _maybeRecoverSilentHomeMqtt() async {
    if (_disposed || !_mqttLive || !_grillMqttOnHomeBroker) return;
    if (state.value.grillDataLive) return;
    final snap = _grillMqtt?.live;
    if (snap != null && snap.isNotEmpty) return;
    final session = _grillMqtt?.sessionSince;
    if (session == null) return;
    final last = _lastLiveAt;
    if (last != null && !last.isBefore(session)) return;

    final age = DateTime.now().difference(session);
    final now = DateTime.now();
    if (age >= const Duration(seconds: 6)) {
      final next = _homeMqttResubscribeAt;
      if (next == null || !now.isBefore(next)) {
        _homeMqttResubscribeAt = now.add(const Duration(seconds: 8));
        try {
          final extras = await _mqttExtraSubscribeTopics();
          await _grillMqtt!.resubscribeLive(extraTopics: extras);
        } catch (e) {
          LinkTrace.instance.mqtt('resubscribe live: $e');
        }
      }
    }
    // Never tear down a home LAN TCP session here: reconnect storms on iOS
    // showed broker "tcp close" every few seconds while the socket was still fine.
    // Resubscribe (above) is enough; if telemetry is wrong, user paths or
    // _openGrillMqtt after a real onDone handle a redial.
  }

  /// Home Wi-Fi: open the broker at the last saved IPv4. Skips Bluetooth and mDNS.
  Future<bool> _openSavedLanMqtt() async {
    if (_disposed || _vpnMove || _splitUnit) return false;
    final wrongUntil = _wrongUnitMqttUntil;
    if (wrongUntil != null && DateTime.now().isBefore(wrongUntil)) {
      return false;
    }
    if (!await PhoneWifiInfo.hasLanWifiIpv4()) return false;
    var saved =
        (await AppSetupStore.loadLastLanIpForActiveDevice())?.trim() ?? '';
    final verified =
        (await AppSetupStore.loadVerifiedLanIpForActiveDevice())?.trim() ?? '';
    if (verified.isNotEmpty &&
        LanHost.isIpv4(verified) &&
        !TailnetHost.isTailnetIpv4(verified)) {
      saved = verified;
    }
    if (!LanHost.isIpv4(saved) || TailnetHost.isTailnetIpv4(saved)) {
      return false;
    }
    if (_mqttLive && _grillMqtt?.boundHost == saved) {
      _markBrokerPath(saved);
      return true;
    }
    try {
      await _bindGrillMqttClientId();
      final extras = await _probeLocalSubscribeExtras();
      await _grillMqtt!.connect(saved, extraSubscribeTopics: extras);
      if (_disposed || !_mqttLive) return false;
      await _rememberBrokerIp(saved);
      _markBrokerPath(saved);
      startBackgroundReconnect();
      return true;
    } catch (e) {
      LinkTrace.instance.mqtt('saved LAN $saved failed: $e');
      return false;
    }
  }

  void _applyPhoneTunnelUp(bool up, {String? reason}) {
    if (_disposed) return;
    final prev = state.value.phoneTunnelUp;
    if (up) {
      _tunnelDownSince = null;
    } else if (prev) {
      // MQTT live over the tunnel means it is up, whatever a status poll says.
      if (_mqttLive && TailnetHost.isTailnetIpv4(_grillMqtt?.boundHost ?? '')) {
        _tunnelDownSince = null;
        return;
      }
      final since = _tunnelDownSince ??= DateTime.now();
      if (DateTime.now().difference(since) < _tunnelDownGrace) return;
    }
    if (prev == up) return;
    state.value = state.value.copyWith(phoneTunnelUp: up);
    final why = reason == null ? '' : ' ($reason)';
    LinkTrace.instance.enroll(
      'in-app phone VPN status: ${up ? "up" : "down"}$why',
    );
    _publishLinkPaths();
  }

  /// Always go through native ensure: it reuses a Running node in a few ms,
  /// but it is also the only place that applies the restart a Wi-Fi <-> cellular
  /// change schedules (node not Running). Skipping it when the cached "up" flag
  /// was set left a dead node behind a live-looking bridge (VPN with no data).
  Future<PhoneTunnelResult> _tunnelNowOrEnsure() async {
    if (!await PhoneTunnel.hasEnrollMaterial()) {
      return const PhoneTunnelResult(up: false, message: 'not enrolled');
    }
    final r = await PhoneTunnel.ensureResilient();
    if (!_disposed) _applyPhoneTunnelUp(r.up, reason: 'ensure');
    return r;
  }

  /// Sync Settings / Remote access with native tsnet (separate from Tailscale iOS app).
  Future<void> refreshPhoneTunnelLiveStatus() async {
    if (_disposed) return;
    final live = await TailscalePlatform.queryPhoneTunnelLive();
    _applyPhoneTunnelUp(
      live.up,
      reason: live.ips.isEmpty ? 'native node' : 'native ${live.ips}',
    );
  }

  /// Start (or re-check) the in-app tailnet node now, in parallel with BLE/LAN.
  /// Called at app launch and on every foreground resume.
  void warmPhoneTunnel() => _kickPhoneTunnel();

  void _kickPhoneTunnel() {
    if (_disposed || _tunnelJob != null) return;
    if (!commandPath.value.remoteVpnCommands) return;
    late final Future<void> tracked;
    tracked = () async {
      await PhoneTunnel.logEnrollSnapshot(reason: 'app open / background');
      if (_disposed) return;
      if (!await PhoneTunnel.hasEnrollMaterial()) {
        await refreshPhoneTunnelLiveStatus();
        LinkTrace.instance.enroll(
          'phone VPN idle: no stored key and node not joined — '
          'on LTE use Tailscale iOS app + saved grill 100.x for cook MQTT',
        );
        return;
      }
      final result = await PhoneTunnel.ensureResilient();
      if (_disposed) return;
      _applyPhoneTunnelUp(result.up, reason: 'after ensure');
      await refreshPhoneTunnelLiveStatus();
    }().whenComplete(() {
      if (identical(_tunnelJob, tracked)) _tunnelJob = null;
    });
    _tunnelJob = tracked;
  }

  /// Grill 100.x from Remote access, MQTT `tailnet_ip`, or a typed tailnet Controller IP.
  Future<String?> _resolvedGrillTailnetIp() async {
    final stored = TailnetHost.normalizeTailnetIp(
      await AppSetupStore.loadTailnetHost(),
    );
    if (stored != null) return stored;
    if (TailnetHost.isTailnetIpv4(_host)) {
      final t = TailnetHost.normalizeTailnetIp(_host)!;
      unawaited(AppSetupStore.saveTailnetHost(t));
      return t;
    }
    final manual = await AppSetupStore.loadManualLanIp();
    if (TailnetHost.isTailnetIpv4(manual)) {
      final t = TailnetHost.normalizeTailnetIp(manual)!;
      unawaited(AppSetupStore.saveTailnetHost(t));
      return t;
    }
    return null;
  }

  Future<bool>? _vpnMqttOpenInFlight;

  /// Open MQTT to the saved tailnet address through the in-app tunnel.
  Future<bool> _openTailnetMqtt({PhoneTunnelResult? tunnelReady}) async {
    if (_disposed) return false;
    if (!commandPath.value.remoteVpnCommands) return false;
    final inflight = _vpnMqttOpenInFlight;
    if (inflight != null) return inflight;
    final job = _openTailnetMqttOnce(tunnelReady: tunnelReady);
    _vpnMqttOpenInFlight = job;
    try {
      return await job;
    } finally {
      if (identical(_vpnMqttOpenInFlight, job)) {
        _vpnMqttOpenInFlight = null;
      }
    }
  }

  /// Grill reachable via the **Tailscale iOS app** (utun), not embedded tsnet.
  static const _tailnetMqttWait = Duration(seconds: 90);

  void _setVpnConnectLabel(String label) {
    if (_disposed) return;
    state.value = state.value.copyWith(
      connected: false,
      linkLabel: label,
    );
  }

  Future<bool> _trySystemTailnetMqtt(String tail) async {
    _setVpnConnectLabel('Tailscale app: HTTP probe $tail…');
    final probe = await TailscalePlatform.probeDirectHttp(
      host: tail,
      port: 80,
      timeout: const Duration(seconds: 6),
    );
    if (probe.reachable) {
      LinkTrace.instance.vpn(
        'Tailscale app HTTP ok — MQTT direct $tail:${GrillMqtt.port}',
      );
    } else {
      if (await PhoneTunnel.hasEnrollMaterial()) {
        // No system VPN route; the in-app node will carry MQTT. Don't burn 90 s.
        LinkTrace.instance.vpn(
          'Tailscale app HTTP probe failed; using in-app phone VPN for $tail',
        );
        return false;
      }
      LinkTrace.instance.vpn(
        'Tailscale app HTTP probe failed; trying MQTT to $tail:${GrillMqtt.port} anyway',
      );
    }
    _setVpnConnectLabel(
      'Tailscale app: MQTT $tail:${GrillMqtt.port} (may take up to 90s)…',
    );
    await _grillMqtt?.close();
    if (_disposed) return false;
    _grillMqtt ??= _newGrillMqtt();
    await _loadAndApplyMqttCreds();
    final extras = await _probeLocalSubscribeExtras();
    try {
      await _grillMqtt!.connect(
        tail,
        extraSubscribeTopics: extras,
        socketTimeout: _tailnetMqttWait,
        connackTimeout: _tailnetMqttWait,
      );
    } catch (e) {
      LinkTrace.instance.vpn('Tailscale app MQTT $tail failed: $e');
      return false;
    }
    if (_disposed || !_mqttLive) return false;
    return true;
  }

  Future<bool> _openTailnetMqttOnce({PhoneTunnelResult? tunnelReady}) async {
    if (_disposed || _vpnMove) return false;
    final backoff = _vpnMqttBackoffUntil;
    if (backoff != null && DateTime.now().isBefore(backoff)) {
      return false;
    }
    final bound = _grillMqtt?.boundHost ?? '';
    if (_mqttLive && TailnetHost.isTailnetIpv4(bound)) {
      _markBrokerPath(bound);
      _vpnMqttBackoffUntil = null;
      return true;
    }
    final tail = await _resolvedGrillTailnetIp();
    if (tail == null) {
      LinkTrace.instance.enroll(
        'cook tailnet blocked: no saved grill 100.x — '
        'send grill Tailscale key over BLE or open app on home Wi-Fi once',
      );
      LinkTrace.instance.vpn(
        'grill not on tailnet yet (no saved 100.x — IDF VPN firmware + BLE auth key)',
      );
      await _grillMqtt?.close();
      state.value = state.value.copyWith(
        connected: false,
        linkLabel: noValidRemoteLabel,
        tailnetLinked: false,
      );
      return false;
    }
    _vpnMove = true;
    try {
      _setVpnConnectLabel('Checking VPN $tail…');
      // In-app node up, or it can start from its saved identity: skip the
      // Tailscale-app HTTP probe (cost ~12 s on every cellular cold start).
      final inAppUp =
          state.value.phoneTunnelUp || await PhoneTunnel.hasEnrollMaterial();
      if (inAppUp) {
        LinkTrace.instance.vpn('in-app phone VPN — skipping Tailscale app path');
      }
      if (!inAppUp && await _trySystemTailnetMqtt(tail)) {
        LinkTrace.instance.vpn('connected $tail (Tailscale app)');
        _vpnMqttBackoffUntil = null;
        _lastVpnMqttFailLog = null;
        _markBrokerPath(tail);
        startBackgroundReconnect();
        return true;
      }
      LinkTrace.instance.vpn(
        'in-app phone VPN: grill tailnet $tail:${GrillMqtt.port}',
      );
      _setVpnConnectLabel('In-app phone VPN starting…');
      PhoneTunnelResult tunnel = tunnelReady ?? await _tunnelNowOrEnsure();
      if (_disposed) return false;
      int? bridge;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (!tunnel.up) {
          tunnel = await _tunnelNowOrEnsure();
        }
        if (!tunnel.up) break;
        bridge = await PhoneTunnel.bridgeTo(tail, port: GrillMqtt.port);
        if (bridge != null) break;
        if (attempt < 2) {
          LinkTrace.instance.vpn(
            'bridge retry ${attempt + 2}/3 (tunnel may be restarting)',
          );
          await Future<void>.delayed(const Duration(milliseconds: 400));
          tunnel = await _tunnelNowOrEnsure();
        }
      }
      if (_disposed) return false;
      if (!tunnel.up) {
        state.value = state.value.copyWith(
          connected: false,
          tailnetLinked: false,
          linkLabel: noValidRemoteLabel,
        );
        return false;
      }
      if (bridge == null) {
        state.value = state.value.copyWith(
          connected: false,
          tailnetLinked: false,
          linkLabel: noValidRemoteLabel,
        );
        return false;
      }
      await _grillMqtt?.close();
      if (_disposed) return false;
      state.value = state.value.copyWith(
        connected: false,
        tailnetLinked: false,
        linkLabel: 'Checking VPN…',
      );
      _grillMqtt ??= _newGrillMqtt();
      _setVpnConnectLabel('In-app VPN: MQTT $tail:${GrillMqtt.port}…');
      await _connectGrillMqttOverVpn(tail, bridge);
      if (_disposed || !_mqttLive) {
        LinkTrace.instance.vpn('connect $tail did not stay up');
        _vpnMqttBackoffUntil = DateTime.now().add(
          _inHandover ? const Duration(seconds: 3) : const Duration(seconds: 10),
        );
        if (!_disposed) {
          state.value = state.value.copyWith(
            connected: false,
            linkLabel: noValidRemoteLabel,
          );
        }
        return false;
      }
      LinkTrace.instance.vpn('connected $tail');
      _vpnMqttBackoffUntil = null;
      _lastVpnMqttFailLog = null;
      _markBrokerPath(tail);
      startBackgroundReconnect();
      return true;
    } catch (e) {
      final text = '$e';
      var hint = '';
      if (text.contains('Future not completed') ||
          text.contains('Controller MQTT timed out')) {
        hint =
            ' LAN MQTT did not answer in time (Tailscale relay can take up to 90s). '
            'Keep the Tailscale iOS app on; retry from home with Wi-Fi off.';
      } else if (text.contains('phone tunnel bridge timed out')) {
        hint =
            ' Phone VPN bridge was blocked (retry); if this persists, grill Tailscale/Wi-Fi may be down.';
      } else if (text.contains('tailnet tcp') || text.contains('unreachable')) {
        hint =
            ' Phone cannot open TCP to the grill on Tailscale (relay or grill Wi-Fi/VPN down).';
      } else if (text.contains('timed out') ||
          text.contains('errno = 110') ||
          text.contains('Connection refused')) {
        hint = ' Check grill is on Wi-Fi with in-app VPN up and MQTT on port 1883.';
      }
      final line = 'connect $tail failed: $text$hint';
      if (line != _lastVpnMqttFailLog) {
        _lastVpnMqttFailLog = line;
        LinkTrace.instance.vpn(line);
      }
      _vpnMqttBackoffUntil = DateTime.now().add(
        _inHandover ? const Duration(seconds: 3) : const Duration(seconds: 20),
      );
      if (!_disposed) {
        state.value = state.value.copyWith(
          connected: false,
          tailnetLinked: tunnelReady?.up ?? state.value.phoneTunnelUp,
          linkLabel: text.contains('login rejected')
              ? 'VPN MQTT login failed'
              : noValidRemoteLabel,
        );
      }
      return false;
    } finally {
      _vpnMove = false;
    }
  }

  DateTime? _lastPrimeLogAt;

  /// LTE only: bring up in-app phone VPN and grill tailnet MQTT without waiting for LAN.
  Future<void> _primeCellularRemoteConnect({required String reason}) async {
    if (_disposed) return;
    await _loadPathPrefs();
    if (await PhoneWifiInfo.hasLanWifiIpv4()) return;
    unawaited(_ensureCloudStatus());
    if (!_remoteVpnCommandsOn()) return;
    if (commandPath.value.useBleForLocal) return;
    if (_bleLinkLive) return;
    // Already on (or moving to) the tailnet broker: nothing to start.
    final bound = _grillMqtt?.boundHost ?? '';
    if ((_mqttLive && TailnetHost.isTailnetIpv4(bound)) || _vpnMove) return;
    final now = DateTime.now();
    final lastLog = _lastPrimeLogAt;
    if (lastLog == null || now.difference(lastLog) > const Duration(seconds: 30)) {
      _lastPrimeLogAt = now;
      LinkTrace.instance.enroll(
        '$reason: cellular only — auto-starting VPN (in-app node + grill 100.x)',
      );
      LinkTrace.instance.path('$reason: phone on cellular, starting VPN connect');
    }
    if (!state.value.connected && !_inHandover) {
      state.value = state.value.copyWith(
        connected: false,
        linkLabel: cellularVpnConnectingLabel,
      );
    }
    unawaited(_followPhoneNetwork());
  }

  /// Wi-Fi off, or the home broker has gone quiet: use the grill tailnet address.
  Future<void> _followPhoneNetwork() async {
    if (_disposed) return;
    await _loadPathPrefs();
    final wifi = await PhoneWifiInfo.hasLanWifiIpv4();
    _notePhoneWifi(wifi);
    if (wifi) {
      final bound = (_grillMqtt?.boundHost ?? '').trim();
      if (!_mqttLive || TailnetHost.isTailnetIpv4(bound)) {
        await _preferHomeLanMqttWhenOnWifi();
      }
    }
    if (_lanCookLive && !_phoneWifiDown) {
      _endHandover('home Wi-Fi broker');
      await _emitPathStatusLog();
      return;
    }
    if (commandPath.value.useBleForLocal && _bleLinkLive) {
      _endHandover('BLE GATT up');
      _markBluetoothLive();
      await _emitPathStatusLog();
      unawaited(_ensureCloudStatus());
      return;
    }
    unawaited(_ensureCloudStatus());
    if (!commandPath.value.remoteVpnCommands) {
      await _emitPathStatusLog();
      return;
    }
    if (commandPath.value.useBleForLocal && _phoneWifiDown && !_bleLinkLive) {
      await _emitPathStatusLog();
      return;
    }
    final bound = _grillMqtt?.boundHost ?? '';
    // On home Wi-Fi stay on the LAN grill broker; do not bounce to tailnet for silence.
    if (wifi && _mqttLive && bound.isNotEmpty && !TailnetHost.isTailnetIpv4(bound)) {
      _kickPhoneTunnel();
      await _emitPathStatusLog();
      return;
    }
    final silent = _lanBrokerSilent();
    final move = TailnetHost.shouldMoveToVpn(
      phoneHasWifi: wifi,
      mqttLive: _mqttLive,
      boundBroker: bound,
      lanBrokerSilent: silent,
    );
    final note =
        'path=${wifi ? "lan" : "cellular"} broker=${bound.isEmpty ? "none" : bound} silent=$silent move=$move';
    if (note != _lastVpnNote) {
      _lastVpnNote = note;
      LinkTrace.instance.vpn(note);
    }
    await _emitPathStatusLog();
    if (!move) {
      _kickPhoneTunnel();
      return;
    }
    if (_vpnMove) return;
    final backoff = _vpnMqttBackoffUntil;
    if (backoff != null &&
        DateTime.now().isBefore(backoff) &&
        !_mqttLive) {
      final secs = backoff.difference(DateTime.now()).inSeconds.clamp(1, 120);
      final cur = state.value.linkLabel.trim();
      if (cur.startsWith('Checking VPN') || cur == cellularVpnConnectingLabel) {
        state.value = state.value.copyWith(
          linkLabel: 'VPN retry in ${secs}s…',
        );
      }
      return;
    }
    if (!wifi && !state.value.connected && !_inHandover) {
      state.value = state.value.copyWith(
        linkLabel: cellularVpnConnectingLabel,
      );
    }
    final tailIp = await _resolvedGrillTailnetIp();
    if (tailIp == null) {
      LinkTrace.instance.enroll(
        'cellular VPN blocked: no saved grill 100.x — BLE grill key or home Wi-Fi once',
      );
      LinkTrace.instance.vpn(
        'need grill 100.x (Remote access or MQTT tailnet_ip on LAN first)',
      );
      if (!wifi && !state.value.connected) {
        state.value = state.value.copyWith(
          linkLabel:
              'Cellular: need grill tailnet IP (Remote access or LAN once)',
        );
      }
      return;
    }
    if (_mqttLive && !TailnetHost.isTailnetIpv4(bound)) {
      if (_bleLinkLive) {
        _endHandover('BLE cook on Wi-Fi');
        LinkTrace.instance.vpn('home broker quiet but BLE up: keep GATT');
      } else {
        _beginHandover('vpn', wifi ? 'home broker quiet' : 'phone on cellular');
        if (wifi) {
          // Do not bounce straight back to a quiet LAN broker.
          _lanReturnCooldownUntil =
              DateTime.now().add(const Duration(seconds: 60));
        }
        LinkTrace.instance.vpn('Wi-Fi/cellular: drop LAN mqtt -> $tailIp');
        await _grillMqtt?.close();
        if (!_disposed) {
          state.value = state.value.copyWith(
            connected: false,
            linkLabel: 'Switching to VPN…',
          );
        }
      }
    }
    if (_disposed) return;
    if (await PhoneTunnel.hasEnrollMaterial()) {
      final tunnel = await _tunnelNowOrEnsure();
      if (_disposed) return;
      if (!tunnel.up) {
        LinkTrace.instance.enroll(
          'cellular: in-app phone VPN not up (${tunnel.message})',
        );
      }
    } else {
      LinkTrace.instance.enroll(
        'cellular: in-app phone VPN skipped (not enrolled) — trying Tailscale app path to $tailIp',
      );
    }
    if (_disposed) return;
    final ok = await _openTailnetMqtt();
    if (_disposed) return;
    if (!ok && !_mqttLive && !state.value.connected) {
      final cur = state.value.linkLabel.trim();
      if (cur.startsWith('Checking VPN')) {
        state.value = state.value.copyWith(linkLabel: noValidRemoteLabel);
      }
    }
  }

  static bool isAutoConnecting(DeviceState s) {
    if (s.connected) return false;
    final label = s.linkLabel;
    return label.startsWith('Connecting') ||
        label.startsWith('Waiting for controller') ||
        label.startsWith('Looking for controller') ||
        label.startsWith('Checking Tailnet') ||
        label.startsWith('Checking VPN') ||
        label.startsWith('Connecting VPN') ||
        label.startsWith('Switching to VPN') ||
        label.startsWith('Tailscale app:') ||
        label.startsWith('In-app VPN:') ||
        label.startsWith('In-app phone VPN') ||
        label.startsWith('VPN retry in') ||
        label.startsWith('Cellular:') ||
        label.startsWith('Reconnecting') ||
        label == wifiConnectingLabel ||
        label == wifiReconnectingLabel;
  }

  Duration get _linkPollInterval => _appBackgroundRefresh
      ? _backgroundPollInterval
      : _foregroundPollInterval;

  void _restartLinkPollTimers() {
    _watchdog?.cancel();
    _poll?.cancel();
    _watchdog = null;
    _poll = null;
    if (!_keepAlive || _demoPaused || _disposed) return;
    final interval = _linkPollInterval;
    _watchdog = Timer.periodic(interval, (_) {
      unawaited(_watchdogTick());
    });
    _poll = Timer.periodic(interval, (_) {
      unawaited(_pollCook());
    });
  }

  /// Slows link polling to 30 s while the app is in the background.
  void setAppBackgroundRefreshActive(bool on) {
    if (_appBackgroundRefresh == on) return;
    _appBackgroundRefresh = on;
    if (_keepAlive && !_demoPaused) {
      _restartLinkPollTimers();
    }
  }

  /// One background refresh pass (MQTT recover, watchdog, optional REST snapshot).
  Future<void> runBackgroundRefreshTick() async {
    if (_disposed || _demoPaused) return;
    await _pollCook();
    await _watchdogTick();
  }

  /// Keep trying the saved host whenever the phone is in use.
  void startBackgroundReconnect() {
    if (_demoPaused) return;
    unawaited(_loadPathPrefs());
    _keepAlive = true;
    _cancelRetry = false;
    unawaited(_refreshPhoneRadios());
    unawaited(_primeCellularRemoteConnect(reason: 'app start'));
    _restartLinkPollTimers();
    _schedulePersistentReconnect();
  }

  void stopBackgroundReconnect() {
    _keepAlive = false;
    _cancelRetry = true;
    _watchdog?.cancel();
    _watchdog = null;
    _poll?.cancel();
    _poll = null;
  }

  void _schedulePersistentReconnect() {
    if (_demoPaused || !_keepAlive || _disposed) return;
    if (_persistentReconnect != null) return;
    _persistentReconnect = _persistentReconnectLoop().whenComplete(() {
      _persistentReconnect = null;
      if (_keepAlive && !_disposed && !state.value.connected) {
        _schedulePersistentReconnect();
      }
    });
  }

  Future<void> _persistentReconnectLoop() async {
    while (_keepAlive && !_disposed) {
      if (_demoPaused) return;
      await _followPhoneNetwork();
      if (_bleLinkLive) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      // A live MQTT session is the data path: never BLE-scan or re-dial over it
      // (that dropped a fresh LAN session ~8 s after every app start).
      if (_mqttLive && !_phoneWifiDown) {
        await _maybeRecoverSilentHomeMqtt();
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      while (_connectRetryInFlight != null && _keepAlive && !_disposed) {
        try {
          await _connectRetryInFlight;
        } catch (_) {
          // Foreground connectWithRetry failed; keep trying.
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (_disposed || !_keepAlive) return;

      var host = _host;
      if (host.isEmpty) {
        host = (await AppSetupStore.loadTrustedHost()) ?? '';
      }
      host = host.trim();
      if (host.isEmpty) {
        state.value = state.value.copyWith(
          connected: false,
          linkLabel: 'Controller host not configured',
        );
        if (await _sleepOrCancelled(const Duration(seconds: 5))) return;
        continue;
      }

      await _refreshPhoneRadios();
      await _loadPathPrefs();
      if (!_phoneLanWifiActive) {
        if (_phoneBleAdapterOn && await _tryBlePrimary()) {
          await _ensureGrillMqtt();
          if (_mqttLive && !_phoneWifiDown) continue;
          if (_bleLinkLive) continue;
        }
        if (commandPath.value.useBleForLocal &&
            (_bleAutoBusy || _ble.isConnected)) {
          if (await _sleepOrCancelled(const Duration(milliseconds: 400))) {
            return;
          }
          continue;
        }
        // Phone Wi-Fi came back during the Bluetooth try above. Wi-Fi is the path.
        if (_phoneLanWifiActive || (_mqttLive && !_phoneWifiDown)) continue;
        if (_remoteVpnCommandsOn()) {
          if (await _openTailnetMqtt()) continue;
          if (!_disposed) {
            state.value = state.value.copyWith(
              connected: false,
              linkLabel: cellularVpnConnectingLabel,
            );
          }
        } else if (!_disposed && !state.value.cloudViewLive) {
          // Cloud view keeps the controller's own status line.
          state.value = state.value.copyWith(
            connected: false,
            linkLabel: smokerNotRespondingLabel,
            statusMsg: smokerNotRespondingLabel,
          );
        }
        if (await _sleepOrCancelled(const Duration(seconds: 3))) return;
        continue;
      }

      if (_mqttLive) continue;
      if (_mqttOpen != null || _connectRetryInFlight != null) {
        if (await _sleepOrCancelled(const Duration(seconds: 1))) return;
        continue;
      }

      _markDisconnectedReconnecting();

      var connected = await _connectActiveLanIpv4IfKnown();
      if (!connected) {
        connected = await _openSavedLanMqtt();
      }
      if (!connected) {
        final lastIp = await _lastLanIpForConnect(host);
        final candidates = lastIp != null && LanHost.isIpv4(lastIp)
            ? <String>[lastIp]
            : LanHost.connectCandidates(
                savedHost: host,
                lastLanIp: lastIp,
              );
        connected = await _connectCandidateLoop(
          candidates: candidates,
          port: _port,
          maxAttempts: 3,
          delay: const Duration(seconds: 1),
          connectingLabel: (target, _) => 'Reconnecting to $target…',
          failureLabel: disconnectedLinkLabel,
        );
      }
      if (!connected && await _tryPairedBlePath()) {
        connected = true;
      }
      if (!connected &&
          _keepAlive &&
          !_disposed &&
          _remoteVpnCommandsOn()) {
        connected = await _tryTailnetConnect(port: _port);
      }
      if (!connected &&
          !_remoteVpnCommandsOn() &&
          !_disposed &&
          !_phoneWifiRejoining &&
          !state.value.cloudViewLive) {
        state.value = state.value.copyWith(
          connected: false,
          linkLabel: smokerNotRespondingLabel,
          statusMsg: smokerNotRespondingLabel,
        );
      }
      if (connected) continue;
      if (!_keepAlive || _disposed) return;
      _markDisconnectedReconnecting();
      if (await _sleepOrCancelled(const Duration(seconds: 3))) return;
    }
  }

  Future<bool> ensureConnected() async {
    if (_disposed || _demoPaused) {
      return state.value.connected && cookPathLive;
    }
    unawaited(_refreshHaStatusPolicy());
    if (state.value.connected && cookPathLive) return true;
    var host = _host.trim();
    if (host.isEmpty) {
      host = (await AppSetupStore.loadTrustedHost())?.trim() ?? '';
    }
    if (host.isNotEmpty &&
        _connectRetryInFlight == null &&
        _persistentReconnect == null) {
      clearLiveTempsUntilValid();
      showWifiConnecting();
      unawaited(
        connectWithRetry(
          host: host,
          maxAttempts: 6,
          delay: const Duration(seconds: 2),
        ),
      );
    } else if (host.isNotEmpty && _connectRetryInFlight == null) {
      clearLiveTempsUntilValid();
      unawaited(
        connectWithRetry(
          host: host,
          maxAttempts: 6,
          delay: const Duration(seconds: 2),
        ),
      );
    }
    startBackgroundReconnect();
    _schedulePersistentReconnect();
    return state.value.connected && cookPathLive;
  }

  Future<void> _watchdogTick() async {
    if (_watchdogBusy || _disposed || !_keepAlive || _demoPaused) return;
    if (firmwareUpdateActive.value) return;
    _watchdogBusy = true;
    try {
      await _refreshPhoneRadios();
      unawaited(_maybeAutoBle());
      unawaited(_maybeLanProbe());
      if (_mqttLive && !state.value.connected) {
        final broker = _grillMqtt?.boundHost.trim() ?? '';
        if (broker.isNotEmpty) {
          _markBrokerPath(broker);
        }
      }
      if (state.value.connected && !_mqttLive && !_bleLinkLive) {
        state.value = state.value.copyWith(
          connected: false,
          mqttBrokerHost: '',
        );
      }
      await _followPhoneNetwork();
      if (state.value.connected && _mqttLive) {
        // Cook MQTT session is up; watchdog must not re-dial or disconnect it.
      } else if (!state.value.connected) {
        _schedulePersistentReconnect();
      }
      await _emitPathStatusLog();
    } finally {
      _watchdogBusy = false;
      _publishLinkPaths();
    }
  }

  void _maybePulsePhoneLanLink() {}

  bool get _mqttLive => _grillMqtt?.isConnected == true;

  bool get mqttSessionUp => _mqttLive;

  String get mqttBrokerLabel {
    final host = (_grillMqtt?.boundHost ?? '').trim();
    return host.isEmpty ? '--' : host;
  }

  /// Clears the phone's MQTT counters. The live session stays up.
  void resetMqttStats() {
    mqttReconnects = 0;
    mqttSessionDrops = 0;
    mqttLastNote = 'Idle';
    mqttStatsTick.value++;
  }

  GrillMqtt _newGrillMqtt() {
    return GrillMqtt(
      onLive: _onGrillLive,
      onAlert: _onGrillAlert,
      onSessionLost: _onGrillMqttDropped,
      // No cook-link command reaches the controller while setup is running.
      cmdHold: () => BleProvisionClient.setupOwns,
    );
  }

  /// Broker closed a live session. Dial the stored IP, then one mDNS lookup.
  void _onGrillMqttDropped() {
    ControllerRegistry.instance.noteLanMqttBroker(null);
    if (_disposed || _intentionalDisconnect || _mqttRecovering) return;
    _mqttRecovering = true;
    mqttSessionDrops++;
    mqttLastNote = 'Server closed the session';
    mqttStatsTick.value++;
    unawaited(_recoverMqttAfterDrop());
  }

  Future<void> _recoverMqttAfterDrop() async {
    try {
      await _ensureGrillMqtt(required: true);
      if (_mqttLive) {
        mqttReconnects++;
        mqttLastNote = 'Reconnected $mqttBrokerLabel';
      } else {
        mqttLastNote = 'Reconnect did not stay up';
      }
    } catch (e) {
      mqttLastNote = 'Reconnect failed';
      LinkTrace.instance.mqtt('session recover: $e');
    } finally {
      _mqttRecovering = false;
      mqttStatsTick.value++;
    }
  }

  /// Cook commands publish on LAN MQTT (monolithic); BLE status alone is not enough.
  bool get grillMqttLive => _mqttLive;

  /// Home LAN MQTT with a fresh or cached cst/live snapshot (not socket-only).
  bool get homeLanTelemetryReady => _homeLanLiveSnapshotUsable();

  /// Phone can send cook commands (MQTT or BLE GATT).
  bool get cookPathLive =>
      _mqttLive || _bleLinkLive;

  /// True after at least one authoritative cook snapshot from the controller.
  bool get grillCookSynced => _grillSnapshotTrusted;

  bool get lanCookPathLive => _lanCookLive;

  bool get bleLinkUp => _bleLinkLive;

  /// Cook/status stream is live (BLE GATT status or LAN MQTT cst/live).
  bool get dataPathLive => state.value.grillDataLive;

  /// Startup Connecting line. Cellular with no local path names the portal.
  String get startupConnectDetail {
    if (_phoneWifiKnown && !_phoneLanWifiActive) {
      return 'No home Wi-Fi or Bluetooth. Connecting to the online portal.';
    }
    return 'Finding your controller on home Wi-Fi and connecting to its MQTT server.';
  }

  bool get _firmwareLinkChromeQuiet {
    final s = state.value;
    final terminal = firmwareNoteIsTerminal(s.fwUpdateNote);
    final step = firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote);
    final starting = firmwareUpdateActive.value && !terminal && s.fwProgress < 0;
    return step || starting;
  }

  /// Home status line: the grill's own message (e.g. "Ready") only while the
  /// data path is live; otherwise the real link state.
  String get homeStatusText {
    if (_firmwareLinkChromeQuiet) return '';
    final s = state.value;
    if (s.cloudViewLive) {
      // The controller's own line from the cloud feed, not the reconnect text.
      final snap = _cloudMqtt?.live;
      if (snap != null) {
        final line = _statusLineFromLiveSnap(snap);
        if (line.isNotEmpty) return line;
      }
      if (_isCookStatusLine(s.statusMsg)) {
        return _polishPanelStatusEcho(s.statusMsg);
      }
      return 'Cloud view';
    }
    if (s.linkLabel.trim() == smokerNotRespondingLabel) {
      return smokerNotRespondingLabel;
    }
    // Bluetooth is the cook path. Show the controller status, not the prompt
    // that tells them to use Bluetooth.
    if (s.grillDataLive && s.activePath == 'ble') {
      return _cookStatusWhileBluetooth(s);
    }
    if (_mqttLive && _grillMqttOnHomeBroker) {
      if (dataPathLive) {
        final msg = s.statusMsg.trim();
        if (msg == wifiReconnectingLabel ||
            msg == wifiConnectingLabel ||
            msg.startsWith('Connecting to ') ||
            msg.startsWith('Reconnecting to ')) {
          final snap = _grillMqtt?.live;
          if (snap != null) {
            final line = _statusLineFromLiveSnap(snap);
            if (line.isNotEmpty) return line;
          }
          if (_phoneLanWifiActive) {
            final snap = _grillMqtt?.live;
            final waiting = snap == null ||
                !_liveJsonHasValidCookTelemetry(snap);
            return waiting
                ? controllerSyncingLabel
                : _polishPanelStatusEcho(
                    s.statusMsg.trim().isNotEmpty ? s.statusMsg : 'Ready',
                  );
          }
        }
        return _polishPanelStatusEcho(s.statusMsg);
      }
      final snap = _grillMqtt?.live;
      if (snap != null) {
        final line = _statusLineFromLiveSnap(snap);
        if (line.isNotEmpty) return line;
      }
      if (s.statusMsg.trim().isNotEmpty) {
        return _polishPanelStatusEcho(s.statusMsg);
      }
    }
    if (dataPathLive) {
      if (_splitUnit && _statusMsgIsBleProvisioning(s.statusMsg)) {
        if (s.activePath == 'ble' || s.linkLabel.trim() == 'Bluetooth') {
          final cook = _cookStatusWhileBluetooth(s);
          if (cook.isNotEmpty) return cook;
        }
        if (s.linkLabel.trim() == 'Wi-Fi') {
          return 'Ready';
        }
      } else {
        return _polishPanelStatusEcho(s.statusMsg);
      }
    }
    if (grillMqttLive && !dataPathLive) {
      if (_grillSnapshotTrusted) {
        final snap = _grillMqtt?.live;
        if (snap != null && _liveJsonHasValidCookTelemetry(snap)) {
          final line = _statusLineFromLiveSnap(snap);
          if (line.isNotEmpty) return line;
        }
      }
      if (_phoneLanWifiActive) {
        return controllerSyncingLabel;
      }
      if (!_remoteVpnCommandsOn()) return remoteVpnCommandsOffLabel;
      return s.vpnLinkUp ? 'Syncing over VPN…' : 'Syncing with controller…';
    }
    if (s.pathHandover) {
      if (_phoneLanWifiActive && (_bleLinkLive || s.activePath == 'ble')) {
        return s.statusMsg.isNotEmpty ? s.statusMsg : 'Bluetooth';
      }
      if (_phoneLanWifiActive && !_bleLinkLive) {
        return 'Connecting on Wi-Fi…';
      }
      if (!_remoteVpnCommandsOn()) return 'Switching connection…';
      return s.vpnLinkUp ? 'Switching to VPN…' : 'Switching connection…';
    }
    final label = s.linkLabel.trim();
    if (label == 'Bluetooth' && (_bleLinkLive || s.grillDataLive)) {
      final cook = _cookStatusWhileBluetooth(s);
      if (cook.isNotEmpty) return cook;
    }
    if (label.isEmpty ||
        label == 'Bluetooth' ||
        label == 'VPN' ||
        label == 'Wi-Fi' ||
        label == wifiConnectingLabel ||
        label == wifiReconnectingLabel ||
        label == 'Connecting…') {
      if (_phoneLanWifiActive) return 'Connecting on Wi-Fi…';
      if (label == 'Bluetooth' && (_bleLinkLive || s.activePath == 'ble')) {
        return '';
      }
      if (!_remoteVpnCommandsOn()) return remoteVpnCommandsOffLabel;
      return s.vpnLinkUp ? 'Connecting VPN…' : 'No connection';
    }
    return label;
  }

  Future<void> _pollCook() async {
    if (_pollBusy || _disposed) return;
    _pollBusy = true;
    try {
      if (_keepAlive && (!_mqttLive || !_grillMqttOnHomeBroker)) {
        await _followPhoneNetwork();
      }
      if (_mqttLive) {
        if (!state.value.connected) {
          _markBrokerPath(_grillMqtt?.boundHost ?? _writeHost);
        }
        // Pure BLE sessions: do not pull up stale LAN MQTT over the phone radio.
        if (_ble.isConnected &&
            !_phoneLanWifiActive &&
            state.value.activePath == 'ble') {
          return;
        }
        await _maybeRecoverSilentHomeMqtt();
        _scheduleNetworkRefresh();
        return;
      }
      if (_ble.isConnected &&
          !_phoneLanWifiActive &&
          state.value.activePath == 'ble') {
        return;
      }
      await _ensureGrillMqtt();
    } catch (_) {
      // Watchdog reconnects if the link is actually dead.
    } finally {
      _pollBusy = false;
      _maybePulsePhoneLanLink();
    }
  }

  Future<void> _closeGrillMqttSession() async {
    await _eventsSub?.cancel();
    _eventsSub = null;
    await _grillMqtt?.close();
    if (!_disposed) {
      state.value = state.value.copyWith(mqttBrokerHost: '');
    }
  }

  Future<void> disconnect({bool clearState = false, bool disconnectBle = true}) async {
    _intentionalDisconnect = true;
    if (disconnectBle) {
      await _ble.disconnect();
    }
    await _closeGrillMqttSession();
    _intentionalDisconnect = false;
    if (clearState) {
      state.value = DeviceState.empty.copyWith(
        linkLabel: _host.isEmpty ? 'Disconnected' : _host,
      );
    }
    unawaited(_emitPathStatusLog());
  }

  /// Tear down LAN grill path before swapping active controller profile.
  /// Cloud MQTT stays up (portal login); [retargetCloudTelemetrySubscription]
  /// moves the telemetry topic to the new controller id.
  Future<void> prepareSwitch() async {
    if (_disposed) return;
    stopBackgroundReconnect();
    cancelConnectRetry();
    _noteMqttConnectSuccess();
    _splitWsBackoffUntil = null;
    _splitWsHoldUntil = null;
    await disconnect(clearState: true);
    _host = '';
    _writeHost = '';
    _manualIp = '';
    _savedLanHost = '';
    _grillSnapshotTrusted = false;
    _bleLocalAdopted = false;
    _verifiedLiveDeviceId = '';
    _activeControllerDeviceId = '';
    _wrongUnitMqttUntil = null;
  }

  /// Reload LAN host, remembered IPv4, and per-controller LAN MQTT login for the active profile.
  Future<void> applyActiveControllerFromPrefs() async {
    if (_disposed) return;
    _host = '';
    _writeHost = '';
    _manualIp = '';
    _grillSnapshotTrusted = false;
    final net = await AppSetupStore.loadNetworkPrefs();
    var mqttId = net['mqttId']?.trim() ?? '';
    if (mqttId.isEmpty) {
      await ControllerRegistry.instance.ensureLoaded();
      final regId = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
      if (regId.isNotEmpty) {
        mqttId = LanHost.normalizeDeviceId(regId) ?? regId;
      }
    }
    final nextId = mqttId.isNotEmpty
        ? (LanHost.normalizeDeviceId(mqttId) ?? mqttId)
        : '';
    if (nextId != _activeControllerDeviceId) {
      _tempsLooksSyncedFor = '';
    }
    _activeControllerDeviceId = nextId;
    final trusted = await AppSetupStore.loadTrustedHost();
    if (trusted != null && trusted.trim().isNotEmpty) {
      _host = LanHost.normalizeDisplay(trusted) ?? trusted.trim();
    }
    final manual = await AppSetupStore.loadManualLanIp();
    if (manual != null && LanHost.isIpv4(manual.trim())) {
      _manualIp = manual.trim();
    }
    final verified = await AppSetupStore.loadVerifiedLanIpForActiveDevice();
    if (verified != null && LanHost.isIpv4(verified)) {
      _writeHost = verified;
    }
    await _reloadSavedLanHost();
    if (LanHost.isSplitRadioId(_activeControllerDeviceId) ||
        LanHost.isSplitRadioId(_host)) {
      applyTwoCpuDiscovery(splitMcu: true);
    }
    if (_splitUnit) {
      await _ensureSplitCmdSeqLoaded();
    }
    await _closeGrillMqttSession();
    if (!_splitUnit) {
      await _loadAndApplyMqttCreds();
    }
    LinkTrace.instance.path(
      'active controller $_activeControllerDeviceId host=$_host ip=$_writeHost',
    );
    unawaited(retargetCloudTelemetrySubscription());
  }

  /// Keep the VPS MQTT socket; subscribe to the active controller's telemetry.
  Future<void> retargetCloudTelemetrySubscription() async {
    if (_disposed) return;
    if (!commandPath.value.sendCookData || !commandPath.value.emailVerified) {
      return;
    }
    if (!_cloudRefreshHold && !_cloudDownlinkWanted) return;
    final prefs = await AppSetupStore.loadNetworkPrefs();
    var id = prefs['mqttId']?.trim() ?? '';
    if (id.isEmpty) {
      final reg = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
      if (reg.isEmpty) return;
      id = LanHost.normalizeDeviceId(reg) ?? reg;
    }
    if (_cloudMqtt?.isConnected == true) {
      try {
        final topic = 'smoker/$id/telemetry/#';
        final switched = _cloudMqtt!.subscribedTopics.isNotEmpty &&
            !_cloudMqtt!.subscribedTopics.contains(topic);
        if (switched) {
          _cloudMqtt!.live?.remove('probes_cloud');
          if (!_sameCloudProbes(
            state.value.probesCloud,
            const ProbesCloudMqtt(),
          )) {
            state.value = state.value.copyWith(
              probesCloud: const ProbesCloudMqtt(),
            );
          }
        }
        await _cloudMqtt!.resubscribeTopics([topic]);
        _publishLinkPaths();
        schedulePortalVersionCheckIfReady(force: true);
      } catch (e) {
        LinkTrace.instance.cloud('phone cloud reader retarget failed: $e');
        unawaited(_ensureCloudStatus());
      }
      return;
    }
    unawaited(_ensureCloudStatus());
  }

  /// Fast reconnect after picker switch (saved IPv4 first, then hostname).
  Future<bool> connectAfterControllerSwitch({required String host}) async {
    if (_disposed || _demoPaused) return false;
    cancelConnectRetry();
    stopBackgroundReconnect();
    _wrongUnitMqttUntil = null;
    final display = LanHost.normalizeDisplay(host) ?? host.trim();
    if (display.isEmpty) return false;
    _host = LanHost.httpHost(display);
    clearLiveTempsUntilValid();
    await _refreshPhoneRadios();
    state.value = state.value.copyWith(
      connected: false,
      linkLabel: 'Connecting to ${LanHost.stripLocalSuffix(display)}…',
      statusMsg: '',
    );
    if (await _connectActiveLanIpv4IfKnown(fastResolve: true)) {
      startBackgroundReconnect();
      return true;
    }
    if (await _openSavedLanMqtt()) {
      startBackgroundReconnect();
      return true;
    }
    final skipFreshResolve = _writeHost.isNotEmpty ||
        (LanHost.isIpv4(_manualIp) && _manualIp.isNotEmpty);
    if (!skipFreshResolve) {
      _writeHost = '';
    }
    final ok = await connectWithRetry(
      host: display,
      maxAttempts: 6,
      delay: const Duration(milliseconds: 400),
      initialDelay: Duration.zero,
      freshLanResolve: !skipFreshResolve,
    );
    if (ok) startBackgroundReconnect();
    return ok;
  }

  Future<void> dispose() async {
    _disposed = true;
    _cloudViewTimer?.cancel();
    _cloudViewTimer = null;
    stopBackgroundReconnect();
    await _closeCloudMqtt();
    await disconnect(clearState: true);
    await _ble.dispose();
    _client.close();
    _cmd.close();
  }

  void _setWaitingSmokerAck(bool waiting) {
    if (_disposed) return;
    state.value = state.value.copyWith(waitingSmokerAck: waiting);
  }

  /// Poll the controller until [probe] is true or [SmokerAck.settleWindow] elapses.
  Future<void> _waitForSmokerAck(
    Future<bool> Function() probe, {
    required String timeoutMessage,
  }) async {
    final deadline = DateTime.now().add(SmokerAck.settleWindow);
    while (DateTime.now().isBefore(deadline)) {
      if (await probe()) {
        await _refreshCookSnapshot();
        return;
      }
      await Future<void>.delayed(SmokerAck.pollInterval);
      await _refreshCookSnapshot();
    }
    throw Exception(timeoutMessage);
  }

  Future<bool> _grillManualAugerIs(bool expected) async {
    final v = await _getBinary(Cs1PotEntities.binaryManualAugerHold);
    return v == expected;
  }

  Future<bool> _grillManualHotrodIs(bool expected) async {
    final v = await _getBinary(Cs1PotEntities.binaryManualHotrodHold);
    return v == expected;
  }

  static const _blePLevels = ['P0', 'P1', 'P2', 'P3', 'P4', 'Adaptive'];

  /// GATT session for BLE pair, Wi-Fi provision, and Tailscale key exchange.
  /// Does not tear down an active MQTT cook link when already connected.
  Future<bool> ensureBleConnectedToGrill({
    Duration scanTimeout = const Duration(seconds: 10),
  }) async {
    if (_disposed) return false;
    if (BleProvisionClient.setupOwns) return false;
    if (_ble.isConnected) return true;
    // The user asked for this link. Pairing may be tried again.
    _bleSecureFailed = false;
    _ble.onStatusCsv = _onBleStatusCsv;
    _ble.onCookAlert = _onCookAlert;
    _ble.onLinkDown = _onBleLinkDown;
    _ble.onBrokerIp = _onBrokerIp;
    LinkTrace.instance.ble('remote: scanning for grill GATT…');
    try {
      final devices = await _ble.scanNearby(timeout: scanTimeout);
      final controllers = devices.where((d) => d.isChainsmoker).toList();
      if (controllers.isEmpty) {
        LinkTrace.instance.ble('remote: no CST1Pot advert in range');
        return false;
      }
      final picked = await _pickBleForActiveUnit(controllers);
      if (picked == null) return false;
      await _ble.connectTo(
        picked.device,
        scanAdvertName: picked.name,
        scanRssi: picked.rssi,
      );
    } catch (e) {
      LinkTrace.instance.ble('remote: BLE connect failed: $e');
      return false;
    }
    final ok = _ble.isConnected && !_disposed;
    if (ok) {
      LinkTrace.instance.ble('remote: GATT connected');
      unawaited(_reconcileGrillTrust());
    }
    return ok;
  }

  /// Cheap CFG STATUS when BLE is already up (e.g. app resume).
  Future<void> reconcileGrillTrustIfBleConnected() async {
    if (_disposed || !_ble.isConnected) return;
    await _reconcileGrillTrust();
  }

  /// Primary link. Stays up when the Chain Smoker is in Bluetooth range.
  Future<String?> _activeUnitHostId() async {
    final trusted = await AppSetupStore.loadTrustedHost();
    final host = _host.trim().isNotEmpty ? _host.trim() : (trusted ?? '').trim();
    final net = await AppSetupStore.loadNetworkPrefs();
    return LanHost.canonicalUnitHost(
      savedHost: host,
      mqttDeviceId: net['mqttId'],
      grillLanHostname: host,
    );
  }

  bool _bleAdvertMatchesUnit(String advertName, String unitHostId) {
    final fromAdvert = Cs1PotBle.lanHostFromAdvert(advertName);
    if (fromAdvert == null) return false;
    final advertId = LanHost.esphomeDeviceName(fromAdvert).toLowerCase();
    final want = LanHost.esphomeDeviceName(unitHostId).toLowerCase();
    if (advertId == want) return true;
    final legacyWant = LanHost.legacyFourHexPortalId(want);
    final legacyAdvert = LanHost.legacyFourHexPortalId(advertId);
    if (legacyWant != null &&
        legacyAdvert != null &&
        legacyWant == legacyAdvert) {
      return true;
    }
    if (legacyWant != null && advertId == legacyWant) return true;
    if (legacyAdvert != null && want == legacyAdvert) return true;
    return false;
  }

  Future<Cs1PotBleAdvert?> _pickBleForActiveUnit(
    List<Cs1PotBleAdvert> controllers,
  ) async {
    if (controllers.isEmpty) return null;
    if (controllers.length == 1) return controllers.first;
    final want = await _activeUnitHostId();
    if (want == null || want.isEmpty) {
      LinkTrace.instance.ble(
        'multiple CST adverts; no active unit id, using strongest RSSI',
      );
      return controllers.first;
    }
    for (final d in controllers) {
      if (_bleAdvertMatchesUnit(d.name, want)) return d;
    }
    LinkTrace.instance.ble(
      'multiple CST adverts; none match $want, using strongest RSSI',
    );
    return controllers.first;
  }

  Future<bool> _tryBlePrimary() async {
    if (_disposed || _cancelRetry) return false;
    if (BleProvisionClient.setupOwns) return false;
    if (!_phoneBleAdapterOn) {
      await _refreshPhoneRadios();
      if (!_phoneBleAdapterOn) return false;
    }
    if (_ble.isConnected) {
      _markBluetoothLive();
      return true;
    }
    if (_bleAutoBusy || _bleSecureFailed) return false;
    if (!_mqttLive) {
      state.value = state.value.copyWith(
        connected: false,
        linkLabel: 'Bluetooth',
      );
    }
    _ble.onStatusCsv = _onBleStatusCsv;
    _ble.onCookAlert = _onCookAlert;
    _ble.onLinkDown = _onBleLinkDown;
    _ble.onBrokerIp = _onBrokerIp;
    try {
      final devices = await _ble.scanNearby(timeout: const Duration(seconds: 6));
      final controllers = devices.where((d) => d.isChainsmoker).toList();
      if (controllers.isEmpty || _disposed || _cancelRetry) return false;
      final picked = await _pickBleForActiveUnit(controllers);
      if (picked == null) return false;
      await _ble.connectTo(picked.device, scanAdvertName: picked.name);
      await _secureCookBle(picked.name);
    } catch (_) {
      return false;
    }
    if (!_ble.isConnected || _disposed) return false;
    if (!commandPath.value.remoteVpnCommands) {
      unawaited(_syncGrillRemoteVpnFlag(false));
    }
    _markBluetoothLive();
    return true;
  }

  void _markBluetoothLive() {
    if (_disposed) return;
    state.value = state.value.copyWith(
      connected: true,
      tailnetLinked: false,
      linkLabel: 'Bluetooth',
      bleLinkUp: true,
      activePath: 'ble',
    );
    _publishLinkPaths();
    unawaited(_ble.readStatusFromCharacteristic());
    unawaited(_reconcileGrillTrust());
  }

  /// Split 2-CPU: drop GATT after LAN MQTT is up unless Settings allows BLE cook.
  void _splitReleaseBleAfterLan() {
    if (!_splitUnit || commandPath.value.useBleForLocal || _disposed) return;
    if (!_mqttLive || !_ble.isConnected) return;
    unawaited(_ble.disconnect());
  }

  bool _statusMsgIsBleProvisioning(String msg) {
    final t = msg.trim();
    if (t.isEmpty) return false;
    if (t.startsWith('BLE:')) return true;
    return GrillBleTrust.isPairingReadyLine(t);
  }

  /// A cook line from the controller. Bluetooth link notes and the
  /// "use Wi-Fi or Bluetooth" prompt are not cook status.
  bool _isCookStatusLine(String msg) {
    final t = msg.trim();
    if (t.isEmpty) return false;
    if (_statusMsgIsBleProvisioning(t)) return false;
    if (t == remoteVpnCommandsOffLabel) return false;
    if (t == smokerNotRespondingLabel) return false;
    if (t == wifiConnectingLabel || t == wifiReconnectingLabel) return false;
    if (t.startsWith('Connecting')) return false;
    return true;
  }

  /// Cook status to show while Bluetooth is the path. The radio's own line is
  /// often "BLE: paired", which is the link, not the cook.
  String _cookStatusWhileBluetooth(DeviceState s) {
    if (_isCookStatusLine(s.statusMsg)) {
      return _polishPanelStatusEcho(s.statusMsg);
    }
    final last = _lastPanelStatusEcho.trim();
    if (_isCookStatusLine(last)) return last;
    return '';
  }

  void _applyGrillBleTrustFromStatus(
    String statusMsg, {
    Map<String, dynamic>? liveJson,
  }) {
    if (GrillBleTrust.needsFreshWifiPair(statusMsg) && !_grillReprovisionSignaled) {
      final ssid = state.value.wifiSsid.trim();
      final joining = ssid.isNotEmpty && ssid != '--';
      if (!joining) {
        _grillReprovisionSignaled = true;
        onGrillRequiresBleSetup?.call();
      }
    }
    final pairingReady =
        _grillBlePairingReadyFrom(liveJson ?? const {}, statusMsg);
    var next = state.value.copyWith(grillBlePairingReady: pairingReady);
    if (GrillBleTrust.isUnpairedLine(statusMsg)) {
      next = next.copyWith(grillBlePaired: false);
    }
    final trust = GrillBleTrust.parse(statusMsg);
    final paired = GrillBleTrust.toNullableBool(trust);
    if (paired != null) {
      if (next.grillBlePaired != paired) {
        next = next.copyWith(grillBlePaired: paired);
        if (paired) {
          _grillTrustMismatchNotified = false;
          next = next.copyWith(grillBlePairingReady: false);
        } else if (GrillBleTrust.requiresPhoneReprovision(statusMsg)) {
          unawaited(_notifyGrillTrustMismatchIfNeeded(statusMsg: statusMsg));
        }
      }
    }
    if (next.grillBlePairingReady == state.value.grillBlePairingReady &&
        next.grillBlePaired == state.value.grillBlePaired) {
      return;
    }
    state.value = next;
  }

  bool _grillBlePairingReadyFrom(
    Map<String, dynamic> j,
    String statusMsg,
  ) {
    if (state.value.grillBlePaired == true) return false;
    final live = j['ble_pairing_ready'];
    if (live is bool) return live;
    return GrillBleTrust.isPairingReadyLine(statusMsg);
  }

  Future<void> _reconcileGrillTrust() async {
    if (_disposed || !_ble.isConnected) return;
    if (_reconcileGrillTrustBusy) return;
    _reconcileGrillTrustBusy = true;
    try {
      final mqttLiveUnpaired =
          _lanCookLive && state.value.grillBlePaired == false;
      if (!mqttLiveUnpaired) {
        final trust = await _ble.fetchGrillBleTrust(attempts: 4);
        final paired = GrillBleTrust.toNullableBool(trust);
        if (paired != null) {
          state.value = state.value.copyWith(grillBlePaired: paired);
          if (paired) {
            _grillTrustMismatchNotified = false;
          }
        }
        if (trust == GrillBleTrustState.unpaired) {
          final status = state.value.statusMsg;
          if (GrillBleTrust.requiresPhoneReprovision(status)) {
            await _notifyGrillTrustMismatchIfNeeded(statusMsg: status);
          }
        }
      }
      final skipCfgHost = mqttLiveUnpaired &&
          state.value.lanHostname.trim().isNotEmpty;
      await _preferGrillTruthOverStaleSavedHost(
        _host,
        queryCfgHost: !skipCfgHost,
      );
    } finally {
      _reconcileGrillTrustBusy = false;
    }
  }

  /// Grill NVS / BLE advert beats a stale phone saved host (e.g. bench d3190).
  Future<String> _preferGrillTruthOverStaleSavedHost(
    String fallbackHost, {
    bool queryCfgHost = true,
  }) async {
    if (_disposed) return fallbackHost;
    final truth = await _readGrillTruthLanHost(queryCfgHost: queryCfgHost);
    if (truth == null || truth.isEmpty) return fallbackHost;
    final adopted = await _adoptGrillLanHostIfNeeded(truth, fallbackHost);
    return adopted ?? fallbackHost;
  }

  Future<String?> _readGrillTruthLanHost({bool queryCfgHost = true}) async {
    if (_ble.isConnected) {
      if (queryCfgHost) {
        final fromCfg = LanHost.normalizeDisplay(await _ble.queryLanHostname());
        if (fromCfg != null && fromCfg.isNotEmpty) return fromCfg;
      }
      final fromAdvert = LanHost.normalizeDisplay(_ble.connectedLanDisplayHost());
      if (fromAdvert != null && fromAdvert.isNotEmpty) return fromAdvert;
    } else if (_phoneBleAdapterOn) {
      final nearby = LanHost.normalizeDisplay(
        await _ble.peekNearbyLanDisplayHost(
          timeout: const Duration(seconds: 4),
        ),
      );
      if (nearby != null && nearby.isNotEmpty) return nearby;
    }
    final fromLive = LanHost.normalizeDisplay(state.value.lanHostname);
    if (fromLive != null && fromLive.isNotEmpty && !LanHost.isIpv4(fromLive)) {
      return fromLive;
    }
    return null;
  }

  Future<String?> _adoptGrillLanHostIfNeeded(
    String truthDisplay,
    String currentConnectHost,
  ) async {
    final truth = LanHost.normalizeDisplay(truthDisplay);
    final live = liveMqttDeviceId.trim();
    final active = _activeControllerDeviceId.trim();
    if (live.isNotEmpty &&
        active.isNotEmpty &&
        !ControllerCommandGate.matches(active, live)) {
      return null;
    }
    if (truth == null || truth.isEmpty || LanHost.isIpv4(truth)) return null;
    final curRaw = currentConnectHost.trim().isNotEmpty
        ? currentConnectHost
        : (_host.trim().isNotEmpty
            ? _host
            : (await AppSetupStore.loadTrustedHost() ?? ''));
    final cur = LanHost.normalizeDisplay(curRaw) ?? curRaw.trim();
    final t = LanHost.stripLocalSuffix(truth).toLowerCase();
    final c = LanHost.stripLocalSuffix(cur).toLowerCase();
    if (t.isEmpty || t == c) return null;
    final mustFix = isBenchPlaceholderHost(cur);
    if (!mustFix) return null;

    await AppSetupStore.saveHostFromBle(truth);
    await _refreshPhoneSetupLatch();
    _savedLanHost = truth;
    _host = LanHost.httpHost(truth);
    if (!state.value.connected) {
      state.value = state.value.copyWith(
        lanHostname: truth,
        linkLabel: truth,
      );
    } else {
      state.value = state.value.copyWith(lanHostname: truth);
    }
    LinkTrace.instance.enroll('adopt grill LAN host $truth (was $cur)');
    onConfiguredHostChanged?.call(truth);
    return truth;
  }

  Future<void> _notifyGrillTrustMismatchIfNeeded({String? statusMsg}) async {
    if (_disposed || _grillTrustMismatchNotified) return;
    if (!await AppSetupStore.isSetupDone()) return;
    final status = (statusMsg ?? state.value.statusMsg).trim();
    if (state.value.grillWifiStaUp == true && _mqttLive) return;
    if (status.contains('connecting to Wi-Fi') || status.contains('Wi-Fi failed')) {
      return;
    }
    final ssid = state.value.wifiSsid.trim();
    if (ssid.isNotEmpty && ssid != '--') return;
    if (!GrillBleTrust.requiresPhoneReprovision(status)) return;
    _grillTrustMismatchNotified = true;
    onGrillTrustMismatch?.call();
  }

  void _onGrillAlert(String text) {
    final alert = CookAlert.fromLive(GrillMqtt.decodeJsonObject(text));
    if (alert == null) return;
    _acceptRecipeAlert(alert);
  }

  /// Hold a recipe alert while status is still empty or waiting. Start can
  /// raise the first notify before `cst/live` reports running.
  void _acceptRecipeAlert(CookAlert alert) {
    if (alert.kind != 'recipe') {
      _presentCookAlert(alert);
      return;
    }
    final status = state.value.recipeStatus.trim();
    if (status.isEmpty ||
        CookAlert.recipeNotifyHold(kind: alert.kind, status: status)) {
      _heldRecipeAlert = alert;
      return;
    }
    if (CookAlert.recipeNotifyIdle(kind: alert.kind, status: status)) {
      unawaited(_silenceCookAlert(alert));
      return;
    }
    _presentCookAlert(alert);
  }

  /// Recipe text on a live frame is posted only while that recipe is running.
  /// A finished cook still carries the last message until the phone acks it.
  /// Waiting keeps a held first notify until the next running frame.
  void _takeCookAlertFromLive(Map<String, dynamic> j) {
    final alert = CookAlert.fromLive(j['alert']);
    final held = _heldRecipeAlert;
    _heldRecipeAlert = null;
    final status = _recipeStatusForAlert(j);
    if (CookAlert.recipeNotifyHold(
      kind: (alert ?? held)?.kind ?? '',
      status: status,
    )) {
      _heldRecipeAlert = alert ?? held;
      return;
    }
    if (alert != null &&
        CookAlert.recipeNotifyIdle(kind: alert.kind, status: status)) {
      unawaited(_silenceCookAlert(alert));
      if (held != null && held.id != alert.id) {
        unawaited(_silenceCookAlert(held));
      }
      return;
    }
    if (held != null &&
        CookAlert.recipeNotifyIdle(kind: held.kind, status: status)) {
      unawaited(_silenceCookAlert(held));
    } else if (held != null) {
      _presentCookAlert(held);
    }
    if (alert != null) {
      _cookAlertGate.ingestLive(j, PhoneAlerts.originLabel(state.value));
    }
  }

  /// Null until this frame, or the phone's last status, says whether a
  /// recipe is running. Empty means the controller has no running recipe.
  String? _recipeStatusForAlert(Map<String, dynamic> j) {
    final recipe = j['recipe'];
    if (recipe is Map) return recipe['status']?.toString() ?? '';
    if (j.containsKey('go') || j.containsKey('mode')) return '';
    final known = state.value.recipeStatus.trim();
    if (known.isEmpty) return null;
    return known;
  }

  void _presentCookAlert(CookAlert alert) {
    _cookAlertGate.ingestTransport(
      alert,
      PhoneAlerts.originLabel(state.value),
    );
  }

  Future<void> _postCookAlert(CookAlert alert) async {
    await PhoneAlerts.instance.show(alert);
    await _ackAlertId(alert.id);
    if (cookAlert.value?.id == alert.id) cookAlert.value = null;
  }

  Future<void> _silenceCookAlert(CookAlert alert) async {
    if (cookAlert.value?.id == alert.id) cookAlert.value = null;
    await PhoneAlerts.instance.dropUnshown(alert.id);
    await PhoneAlerts.instance.cancelScheduled();
    await _ackAlertId(alert.id);
  }

  Future<void> _ackAlertId(String id) async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return;
    final phone = await PushNotify.instance.phoneKey();
    final fields = <String, dynamic>{
      'alert_ack': trimmed,
      'alert_phone': phone,
    };
    final mqtt = _grillMqtt;
    if (mqtt != null) {
      try {
        await mqtt.publishCmd(fields);
      } catch (_) {}
    }
    if (_ble.isConnected) {
      final safeId = trimmed.replaceAll('|', '');
      try {
        await _ble.sendCommand('ACK|$safeId|$phone');
      } catch (_) {}
    }
    unawaited(
      PushNotify.instance.reportShown(
        deviceId: _activeControllerDeviceId,
        eventId: trimmed,
      ),
    );
  }

  Future<void> ackCookAlert() async {
    final alert = cookAlert.value;
    cookAlert.value = null;
    if (alert == null) return;
    await _ackAlertId(alert.id);
  }

  void _onCookAlert(CookAlert alert) {
    _acceptRecipeAlert(alert);
  }

  void _onBrokerIp(String ip) {
    unawaited(_applyBrokerIp(ip));
  }

  /// ble_ip from the controller. Reconnect MQTT only when the address changes.
  Future<void> _applyBrokerIp(String ip) async {
    if (_disposed || !LanHost.isIpv4(ip)) return;
    if (TailnetHost.isTailnetIpv4(ip)) return;
    final onLan = await PhoneWifiInfo.hasLanWifiIpv4();
    if (!onLan) {
      await _rememberBrokerIp(ip);
      if (!_mqttLive && !_vpnMove) {
        unawaited(_followPhoneNetwork());
      }
      return;
    }
    final current = _writeHost.trim();
    if (_mqttLive && current == ip) return;
    await _rememberBrokerIp(ip);
    if (_mqttLive && current.isNotEmpty && current != ip) {
      await _grillMqtt?.close();
    }
    if (_mqttLive) return;
    try {
      await _ensureGrillMqtt();
    } catch (_) {}
  }

  void _onBleLinkDown() {
    if (_disposed) return;
    if (_bleActive) LinkTrace.instance.path('BLE link down: data path leaves BLE');
    _bleActive = false;
    _bleStrongReads = 0;
    _bleCsvAt = null;
    _bleStandbyCook = null;
    _bleSecure = false;
    _publishLinkPaths();
    // The fallback setting holds this link the way Android does. A drop
    // reconnects. It does not end the cook path or offer VPN.
    if (commandPath.value.useBleForLocal && !_bleSecureFailed) {
      _bleAutoNextAt = null;
      unawaited(_maybeAutoBle());
    }
    if (state.value.linkLabel != 'Bluetooth') return;
    if (_mqttLive) return;
    if (commandPath.value.useBleForLocal && !_phoneLanWifiActive) return;
    unawaited(_refreshPhoneRadios().then((_) {
      if (_disposed) return;
      if (_phoneLanWifiActive) {
        _markDisconnectedReconnecting();
        return;
      }
      state.value = state.value.copyWith(
        connected: false,
        linkLabel: _cellularOfflineLinkLabel(),
      );
      if (_remoteVpnCommandsOn()) {
        unawaited(_followPhoneNetwork());
      }
    }));
  }

  /// Cook fields from one Bluetooth status line. Same keys the Wi-Fi ack checks.
  Map<String, dynamic> _bleCookAckFromCsv(List<String> parts) {
    final setF = int.tryParse(parts[4].trim());
    final pIndex = int.tryParse(parts[7].trim()) ?? 0;
    final pLevel = _blePLevels[pIndex.clamp(0, _blePLevels.length - 1)];
    final go = parts[5].trim() == '1';
    final primeActive = parts[10].trim() == '1';
    final flags = int.tryParse(parts[13].trim()) ?? 0;
    final hasFlags = flags >= 16;
    final hasMore = hasFlags && (flags & 512) != 0;
    final bleRecipe = (flags & 128) != 0
        ? 'waiting'
        : (flags & 256) != 0
            ? 'running'
            : '';
    final bleSuspended = hasMore && (flags & (1 << 22)) != 0;
    final String cookMode;
    if (parts[6].trim() == '1') {
      cookMode = 'Smoke';
    } else if (go) {
      cookMode = 'Heat';
    } else if (hasFlags) {
      cookMode = (flags & 32) != 0 ? 'Heat' : 'Off';
    } else {
      cookMode = 'Heat';
    }
    return {
      'go': go,
      'cook_mode': cookMode,
      'p_level': pLevel,
      if (setF != null && setF >= 0) 'setpoint_f': setF,
      'prime_active': primeActive,
      if (hasFlags) 'fan_on': (flags & 2) != 0,
      if (hasFlags) 'manual_auger': (flags & 4) != 0,
      if (hasFlags) 'manual_hotrod': (flags & 8) != 0,
      if (hasMore) 'door_mode': (flags & (1 << 23)) != 0,
      if (hasMore)
        'recipe': {'status': bleRecipe, 'suspended': bleSuspended},
    };
  }

  /// Standby Bluetooth already has the controller's cook fields once a second.
  /// Wi-Fi status can sit for the 5 s heartbeat while that radio is up.
  bool _standbyBleConfirms(Map<String, dynamic> ackWant) {
    if (!commandPath.value.useBleForLocal || _phoneWifiDown) return false;
    if (!_ble.isConnected || !_bleSecure) return false;
    final live = _bleStandbyCook;
    if (live == null) return false;
    return _matcher.matchesAgainst(ackWant, live);
  }

  void _onBleStatusCsv(String csv) {
    if (_disposed) return;
    if (!_grillSnapshotTrusted && !_bleCsvHasValidCookTelemetry(csv)) {
      return;
    }
    _grillSnapshotTrusted = true;
    final parts = csv.split(',');
    if (parts.length < 15) return;
    // Field 15+ is status text; it may contain commas.
    final statusMsg = parts.sublist(14).join(',').trim();
    _applyGrillBleTrustFromStatus(statusMsg);
    // Keep the cook line. "BLE: paired" only says the link is up.
    final shownStatus = _isCookStatusLine(statusMsg)
        ? statusMsg
        : (_isCookStatusLine(state.value.statusMsg)
            ? state.value.statusMsg
            : (_isCookStatusLine(_lastPanelStatusEcho)
                ? _lastPanelStatusEcho
                : statusMsg));
    final wasFresh = _bleCsvFresh;
    _bleCsvAt = DateTime.now();
    if (commandPath.value.useBleForLocal && _ble.isConnected) {
      _bleStandbyCook = _bleCookAckFromCsv(parts);
    }
    if (!wasFresh) _publishLinkPaths();
    // LAN/VPN MQTT wins only when that path is actively delivering live snapshots.
    final path = state.value.activePath;
    if (!commandPath.value.useBleForLocal) return;
    if (_phoneLanWifiActive && _splitUnit && _mqttLive) return;
    if (_phoneLanWifiActive && dataPathLive && (path == 'lan' || path == 'vpn')) {
      return;
    }
    final chamber = int.tryParse(parts[1].trim());
    final firepot = int.tryParse(parts[3].trim());
    final setF = int.tryParse(parts[4].trim());
    final pIndex = int.tryParse(parts[7].trim()) ?? 0;
    final pLevel = _blePLevels[pIndex.clamp(0, _blePLevels.length - 1)];
    final chamberF = _cookTempF(chamber);
    final firepotF = _cookTempF(firepot);
    final go = parts[5].trim() == '1';
    final primeActive = parts[10].trim() == '1';
    // Field 14 carries flags on the 2CPU radio: 16 marks them present, then
    // 1 prime, 2 fan, 4 manual auger, 8 manual igniter, 32 Heat selected.
    // 512 marks the next group: 64 resume after power loss, 128 recipe
    // waiting, 256 recipe running, and max power loss in 30 s units from bit 10.
    // Bit 22 is recipe suspended.
    final flags = int.tryParse(parts[13].trim()) ?? 0;
    final hasFlags = flags >= 16;
    final hasMore = hasFlags && (flags & 512) != 0;
    final bleRecipe = (flags & 128) != 0
        ? 'waiting'
        : (flags & 256) != 0
            ? 'running'
            : '';
    final bleSuspended = hasMore && (flags & (1 << 22)) != 0;
    final String cookMode;
    if (parts[6].trim() == '1') {
      cookMode = 'Smoke';
    } else if (go) {
      cookMode = 'Heat';
    } else if (hasFlags) {
      cookMode = (flags & 32) != 0 ? 'Heat' : 'Off';
    } else {
      cookMode = 'Heat';
    }
    final bleLive = <String, dynamic>{
      'go': go,
      'cook_mode': cookMode,
      'p_level': pLevel,
      if (setF != null && setF >= 0) 'setpoint_f': setF,
      'prime_active': primeActive,
      if (hasFlags) 'fan_on': (flags & 2) != 0,
      if (hasFlags) 'manual_auger': (flags & 4) != 0,
      if (hasFlags) 'manual_hotrod': (flags & 8) != 0,
      if (hasMore) 'door_mode': (flags & (1 << 23)) != 0,
      if (hasMore) 'door_left_s': (flags >> 24) & 127,
      if (hasMore) 'resume_power_loss': (flags & 64) != 0,
      if (hasMore) 'resume_max_s': (flags >> 10) * 30,
      if (hasMore)
        'recipe': {'status': bleRecipe, 'suspended': bleSuspended},
    };
    final previous = state.value;
    state.value = _keepSetpointReadback(_paintCookHold(
      previous.copyWith(
      connected: true,
      linkLabel: 'Bluetooth',
      go: go,
      cookMode: cookMode,
      pLevel: pLevel,
      setpointF: setF != null && setF >= 0
          ? setF.toDouble()
          : previous.setpointF,
      applyChamberF: true,
      applyFirepotF: true,
      chamberF: chamberF,
      firepotF: firepotF,
      augerOn: parts[8].trim() == '1',
      hotrodOn: parts[9].trim() == '1',
      primeActive: primeActive,
      doorMode: hasMore ? (flags & (1 << 23)) != 0 : previous.doorMode,
      doorLeftS: hasMore ? (flags >> 24) & 127 : previous.doorLeftS,
      fanOn: hasFlags ? (flags & 2) != 0 : null,
      manualAugerHold: hasFlags ? (flags & 4) != 0 : null,
      resumePowerLoss: hasMore ? (flags & 64) != 0 : null,
      resumeMaxS: hasMore ? (flags >> 10) * 30 : null,
      recipeWaiting: hasMore ? bleRecipe == 'waiting' : null,
      recipeStatus: hasMore ? bleRecipe : null,
      recipeSuspended: hasMore ? bleSuspended : null,
      statusMsg: shownStatus,
    ),
      previous,
      bleLive,
    ), bleLive);
    _publishLinkPaths();
  }

  /// Bluetooth carries the cook when its switch is on, Wi-Fi is not live, and
  /// the link is paired. A 2CPU controller must also be the active one.
  bool _preferBleCook() =>
      commandPath.value.useBleForLocal &&
      _bleLinkLive &&
      _bleSecure &&
      (_bleUnitMatch || !_splitUnit) &&
      (!_lanCookLive || _phoneWifiDown);

  /// Fields the grill must reflect before we treat a cook command as done.
  Map<String, dynamic> _cookAckWant(Map<String, dynamic> fields) {
    final want = Map<String, dynamic>.from(fields);
    final mode = want['cook_mode'];
    if (mode is String && (mode == 'Heat' || mode == 'Smoke') && !want.containsKey('go')) {
      want['go'] = true;
    }
    return want;
  }

  Future<void> _ensureSplitCmdSeqLoaded() async {
    final dev = _activeControllerDeviceId.trim();
    if (dev.isEmpty) return;
    final stored = await AppSetupStore.loadSplitCmdSeq(dev);
    if (stored > _splitCmdSeq) {
      _splitCmdSeq = stored;
      return;
    }
    if (_splitCmdSeq == 0 && stored == 0) {
      final phone = (await AppSetupStore.lanMqttClientId()).hashCode.abs() % 200;
      _splitCmdSeq =
          DateTime.now().millisecondsSinceEpoch ~/ 1000 + phone * 1000000;
    }
  }

  Future<int> _nextSplitCmdId() async {
    await _ensureSplitCmdSeqLoaded();
    final cmdId = ++_splitCmdSeq;
    final dev = _activeControllerDeviceId.trim();
    if (dev.isNotEmpty) {
      unawaited(AppSetupStore.saveSplitCmdSeq(dev, _splitCmdSeq));
    }
    return cmdId;
  }

  bool _splitWsInBackoff() {
    final until = _splitWsBackoffUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _splitWsNoteConnectFailed(String message) {
    final now = DateTime.now();
    if (message == _lastSplitConnectLog &&
        _lastSplitConnectLogAt != null &&
        now.difference(_lastSplitConnectLogAt!) <
            const Duration(seconds: 25)) {
      _splitWsBackoffUntil ??= now.add(const Duration(seconds: 18));
      _splitWsHoldUntil ??= now.add(const Duration(seconds: 25));
      return;
    }
    _lastSplitConnectLog = message;
    _lastSplitConnectLogAt = now;
    _splitWsBackoffUntil = now.add(const Duration(seconds: 18));
    _splitWsHoldUntil = now.add(const Duration(seconds: 25));
    LinkTrace.instance.path(message);
  }

  Future<String?> _splitLanIpv4ForConnect() async {
    final id = _activeControllerDeviceId.trim();
    if (id.isNotEmpty) {
      final ip = await ControllerRegistry.instance.resolveLanIpv4ForRelink(id);
      if (ip != null &&
          LanHost.isIpv4(ip) &&
          !TailnetHost.isTailnetIpv4(ip)) {
        return ip;
      }
    }
    for (final raw in [_manualIp, _writeHost, state.value.wifiIp]) {
      final t = raw.trim();
      if (LanHost.isIpv4(t) && !TailnetHost.isTailnetIpv4(t)) return t;
    }
    var host = _host.trim();
    if (host.isEmpty) {
      host = (await AppSetupStore.loadTrustedHost())?.trim() ?? '';
    }
    if (host.isEmpty) return null;
    if (LanHost.isIpv4(host) && !TailnetHost.isTailnetIpv4(host)) {
      return host;
    }
    return TailscalePlatform.resolveLanIpv4(host);
  }

  bool _splitLanHoldActive() {
    if (_splitWsReconnecting) return true;
    final hold = _splitWsHoldUntil;
    return hold != null && DateTime.now().isBefore(hold);
  }

  /// The MQTT session can still be up after a missed status.
  /// A fresh connection gets the snapshot that already includes the command.
  Future<bool> _splitCmdLandedAfterRefresh(Map<String, dynamic> fields) async {
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (DateTime.now().isBefore(deadline) && !_disposed) {
      final live = _splitStatusSnapshot();
      if (live != null && _splitStatusConfirmsCommand(fields, live)) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!_mqttLive) return false;
    final retryUntil = DateTime.now().add(const Duration(seconds: 2));
    while (DateTime.now().isBefore(retryUntil) && !_disposed) {
      final live = _splitStatusSnapshot();
      if (live != null && _splitStatusConfirmsCommand(fields, live)) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return false;
  }

  /// OFF must not sit behind an earlier Heat/Smoke wait on the serial chain.
  void _preemptSplitCookQueue() {
    final wait = _splitCmdWait;
    _splitCmdWait = null;
    _splitCmdFields = null;
    if (wait != null && !wait.isCompleted) {
      wait.complete(null);
    }
    _splitCookChain = Future<void>.value();
  }

  /// Split 2-CPU: publish on LAN MQTT and wait for the UART ACK forwarded
  /// as `{kind:cmd}`. A newer tap replaces the in-flight wait so Off/Heat/Smoke
  /// are not stuck behind the previous 4 s confirmation.
  Future<void> _cookPrimarySplit(
    Map<String, dynamic> fields,
    String timeoutMessage,
  ) async {
    _preemptSplitCookQueue();
    final run = _cookPrimarySplitOnce(fields, timeoutMessage);
    _splitCookChain = run.catchError((_) {});
    await run;
  }

  Future<void> _recoverSplitLanAfterCookFail() async {
    if (!_splitUnit || _disposed) return;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (_disposed) return;
    if (_mqttLive && _grillMqtt?.live != null) {
      _splitFailUntil = null;
      _splitFailMsg = '';
      if (state.value.statusMsg.contains("didn't confirm")) {
        state.value = state.value.copyWith(statusMsg: '');
      }
    }
  }

  Future<void> _cookPrimarySplitOnce(
    Map<String, dynamic> fields,
    String timeoutMessage,
  ) async {
    if (!_mqttLive) {
      await _ensureGrillMqtt(required: true);
    }
    if (!_mqttLive) {
      LinkTrace.instance.path('split cook failed: LAN link not up');
      _revertSplitCook('link-down');
      throw Exception("Controller didn't confirm (link down)");
    }
    final cmdId = await _nextSplitCmdId();
    final wire = Map<String, dynamic>.from(fields)..['cmd_id'] = cmdId;
    final wait = Completer<String?>();
    _splitCmdWait = wait;
    _splitCmdId = cmdId;
    _splitCmdFields = Map<String, dynamic>.from(fields);
    try {
      await _publishGrillCmd(wire);
      final reason = await wait.future.timeout(const Duration(seconds: 4));
      if (reason != null) {
        LinkTrace.instance.path('split cmd nak: $reason');
        _revertSplitCook(reason);
        unawaited(_recoverSplitLanAfterCookFail());
        throw Exception(_splitFailUserText(reason));
      }
      _dropCookHold();
    } on TimeoutException {
      if (await _splitCmdLandedAfterRefresh(fields)) {
        if (identical(_splitCmdWait, wait)) {
          _splitCmdWait = null;
          _splitCmdFields = null;
        }
        _dropCookHold();
        return;
      }
      if (identical(_splitCmdWait, wait)) {
        _splitCmdWait = null;
        _splitCmdFields = null;
      }
      LinkTrace.instance.path('split cmd timeout: $timeoutMessage');
      if (await _splitCmdLandedAfterRefresh(fields)) {
        _dropCookHold();
        return;
      }
      _revertSplitCook('timeout');
      unawaited(_recoverSplitLanAfterCookFail());
      throw Exception("Controller didn't confirm (timeout)");
    } catch (e) {
      if (identical(_splitCmdWait, wait)) {
        _splitCmdWait = null;
        _splitCmdFields = null;
      }
      if (e is! TimeoutException) {
        unawaited(_recoverSplitLanAfterCookFail());
      }
      rethrow;
    }
  }

  /// Wi-Fi first, then BLE if that switch is on, then the user's VPN for commands.
  Future<void> _cookPrimary(Map<String, dynamic> fields, String timeoutMessage) async {
    _requireCommandTarget();
    _armCookHold(fields);
    _applyOptimisticCookFields(fields);
    try {
    await _loadPathPrefs();
    final localOnly = PhoneLinkPolicy.isLocalOnly(fields);
    if (_lanCookLive && !_phoneWifiDown) {
      await _ensureGrillMqtt(required: true);
      await _cookViaMqtt(fields, timeoutMessage);
      return;
    }
    // Phone Wi-Fi is down and Bluetooth is the fallback. Bring that link up
    // and send on it. Do not ask to start the VPN.
    if (_phoneWifiDown &&
        commandPath.value.useBleForLocal &&
        !_preferBleCook() &&
        !_bleSecureFailed) {
      _bleAutoNextAt = null;
      await _maybeAutoBle();
    }
    if (_phoneWifiDown && commandPath.value.useBleForLocal) {
      if (!_preferBleCook()) {
        throw Exception('Bluetooth is not connected');
      }
      if (localOnly && !BleCookBridge.canHandleOnBle(fields)) {
        throw Exception('That setting needs Wi-Fi or Bluetooth');
      }
      if (await _cookViaBle(fields, timeoutMessage)) return;
      throw Exception(timeoutMessage);
    }
    if (_preferBleCook()) {
      if (localOnly && !BleCookBridge.canHandleOnBle(fields)) {
        throw Exception('That setting needs Wi-Fi or Bluetooth');
      }
      if (await _cookViaBle(fields, timeoutMessage)) return;
      throw Exception(timeoutMessage);
    }
    if (localOnly) {
      throw Exception('That setting needs Wi-Fi or Bluetooth');
    }
    // VPN start is off for now. Do not ask, and do not turn the switch on.
    if (!commandPath.value.remoteVpnCommands) {
      throw Exception('Commands are unavailable');
    }
    await _cookOverVpnWithRetries(fields, timeoutMessage);
    } catch (_) {
      _restoreCookBaseline();
      _dropCookHold();
      rethrow;
    }
  }

  bool _cookFieldSticks(Map<String, dynamic> fields) {
    return fields.containsKey('cook_mode') ||
        fields.containsKey('manual_auger') ||
        fields.containsKey('manual_hotrod') ||
        fields.containsKey('fan_on');
  }

  /// LAN confirm waits for `cst/live` (same path as mode). The wait ends as soon
  /// as the field matches; 8 s covers the radio's 5 s heartbeat if the immediate
  /// publish is missed.
  Duration _mqttAckWaitForFields({required bool viaVpn}) {
    if (viaVpn) return const Duration(seconds: 45);
    return SmokerAck.settleWindow;
  }

  bool? _liveBool(Map<String, dynamic> j, String key) {
    final v = j[key];
    return v is bool ? v : null;
  }

  void _restoreCookBaseline() {
    final base = _pendingCookBaseline;
    final pendingDoor = _pendingCook != null && _pendingCook!.containsKey('door_mode');
    if (base == null) {
      if (pendingDoor) {
        state.value = state.value.copyWith(doorMode: false, doorLeftS: 0);
      }
      return;
    }
    var next = state.value;
    if (base['go'] is bool) next = next.copyWith(go: base['go'] as bool);
    final mode = base['cook_mode'];
    if (mode is String && mode.isNotEmpty) {
      next = next.copyWith(cookMode: mode);
    }
    next = next.copyWith(pLevel: _pLevelFromLiveJson(base, next.pLevel));
    final sp = base['setpoint_f'];
    if (sp is num) next = next.copyWith(setpointF: sp.toDouble());
    final auger = _liveBool(base, 'auger_on');
    final hotrod = _liveBool(base, 'hotrod_on');
    final fan = _liveBool(base, 'fan_on');
    final augerHold = _liveBool(base, 'manual_auger');
    if (auger != null) next = next.copyWith(augerOn: auger);
    if (hotrod != null) next = next.copyWith(hotrodOn: hotrod);
    if (fan != null) next = next.copyWith(fanOn: fan);
    if (augerHold != null) next = next.copyWith(manualAugerHold: augerHold);
    final door = _liveBool(base, 'door_mode');
    if (door != null) {
      final left = base['door_left_s'];
      next = next.copyWith(
        doorMode: door,
        doorLeftS: left is num ? left.round() : (door ? next.doorLeftS : 0),
      );
    } else if (pendingDoor) {
      next = next.copyWith(doorMode: false, doorLeftS: 0);
    }
    final firepot = _liveBool(base, 'firepot_tc');
    if (firepot != null) next = next.copyWith(firepotTc: firepot);
    final cookDiag = _liveBool(base, 'cook_diag');
    if (cookDiag != null) next = next.copyWith(cookDiag: cookDiag);
    final meatOn = _meatProbeOnFromLive(base);
    final meatCal = _meatProbeCalFromLive(base);
    if (meatOn != null) next = next.copyWith(meatProbeOn: meatOn);
    if (meatCal != null) next = next.copyWith(meatProbeCalF: meatCal);
    final meatProfile = meatProbeProfileFromLive(base);
    final meatCurves = meatProbeCurvesFromLive(base);
    if (meatProfile != null) next = next.copyWith(meatProbeProfile: meatProfile);
    if (meatCurves != null) next = next.copyWith(meatProbeCurves: meatCurves);
    meatCalFromLive(base, apply: (names, used) {
      next = next.copyWith(meatCalNames: names, meatCalUsed: used);
    });
    final bright = base['brightness_pct'];
    if (bright is num) next = next.copyWith(brightnessPct: bright.toDouble());
    final sleep = base['backlight_sleep_min'];
    if (sleep is num) next = next.copyWith(backlightSleepMin: sleep.round());
    final tz = base['tz_id'];
    if (tz is String) next = next.copyWith(tzId: tz);
    final relight = base['relight_f'];
    if (relight is num) next = next.copyWith(relightF: relight.toDouble());
    final chamberCal = base['chamber_cal_offset_f'];
    if (chamberCal is num) {
      next = next.copyWith(chamberCalOffsetF: chamberCal.toDouble());
    }
    final units = _liveBool(base, 'units_f');
    if (units != null) next = next.copyWith(unitsFahrenheit: units);
    final theme = _liveBool(base, 'theme_dark');
    if (theme != null) next = next.copyWith(themeDark: theme);
    state.value = next;
  }

  void _armCookHold(Map<String, dynamic> fields) {
    final want = _cookAckWant(fields);
    final next = <String, dynamic>{};
    for (final key in const [
      'go',
      'cook_mode',
      'p_level',
      'setpoint_f',
      'manual_auger',
      'manual_hotrod',
      'fan_on',
      'door_mode',
      'meat_probe',
      'meat_probe_on',
      'meat_probe_cal_f',
      'meat_probe_profile',
      'meat_probe_curve',
      'meat_cal_name',
      'slot',
      'name',
      'a',
      'b',
      'c',
      'firepot_tc',
      'cook_diag',
      'brightness_pct',
      'relight_f',
      'chamber_cal_offset_f',
      'units_f',
      'theme_dark',
    ]) {
      if (want.containsKey(key)) next[key] = want[key];
    }
    if (next.isEmpty) return;
    _pendingCook = next;
    _pendingCookBaseline = _lastCookLive == null
        ? null
        : Map<String, dynamic>.from(_lastCookLive!);
    final viaVpn = TailnetHost.isTailnetIpv4(_grillMqtt?.boundHost ?? '');
    _cookHoldUntil = DateTime.now().add(_mqttAckWaitForFields(viaVpn: viaVpn));
  }

  void _dropCookHold() {
    _pendingCook = null;
    _pendingCookBaseline = null;
    _cookHoldUntil = null;
  }

  Object? _liveCookField(String key, Map<String, dynamic> live) {
    switch (key) {
      case 'go':
        return live['go'];
      case 'cook_mode':
        return live['cook_mode'];
      case 'p_level':
        return _pLevelFromLiveJson(live, '');
      case 'setpoint_f':
        final v = live['setpoint_f'];
        return v is num ? v.toDouble() : double.tryParse('$v');
      default:
        return live[key];
    }
  }

  bool _panelOverridesPending(
    Map<String, dynamic> pending,
    Map<String, dynamic> live,
  ) {
    if (_matcher.matchesAgainst(pending, live)) return false;
    final base = _pendingCookBaseline;
    if (base == null || base.isEmpty) return false;
    for (final key in const [
      'go',
      'cook_mode',
      'p_level',
      'setpoint_f',
      'manual_auger',
      'manual_hotrod',
      'fan_on',
    ]) {
      if (!pending.containsKey(key)) continue;
      final b = _liveCookField(key, base);
      final l = _liveCookField(key, live);
      if (b == l) continue;
      if (!_matcher.matchesAgainst({key: pending[key]}, live)) {
        return true;
      }
    }
    return false;
  }

  void _noteCookLive(Map<String, dynamic> live) {
    final pending = _pendingCook;
    if (pending != null && _panelOverridesPending(pending, live)) {
      _pendingCook = null;
      _pendingCookBaseline = null;
      _cookHoldUntil = null;
    }
    _lastCookLive = live;
    final pendingAfter = _pendingCook;
    if (pendingAfter == null) return;
    if (_matcher.matchesAgainst(pendingAfter, live)) {
      final ts = live['ts_ms'];
      if (ts is num) _cookEchoTs = ts.toInt();
      _pendingCook = null;
      _pendingCookBaseline = null;
      _cookHoldUntil = null;
      return;
    }
    final left = Map<String, dynamic>.from(pendingAfter);
    for (final key in pendingAfter.keys.toList()) {
      final sub = <String, dynamic>{key: pendingAfter[key]};
      if (key == 'meat_probe_on' ||
          key == 'meat_probe_cal_f' ||
          key == 'meat_probe_profile') {
        final idx = pendingAfter['meat_probe'];
        if (idx != null) sub['meat_probe'] = idx;
      }
      if (key == 'meat_probe_curve' ||
          key == 'name' ||
          key == 'a' ||
          key == 'b' ||
          key == 'c') {
        for (final k in ['meat_probe_curve', 'name', 'a', 'b', 'c']) {
          if (pendingAfter.containsKey(k)) sub[k] = pendingAfter[k];
        }
      }
      if (key == 'meat_cal_name' || key == 'slot') {
        if (pendingAfter.containsKey('meat_cal_name')) {
          sub['meat_cal_name'] = pendingAfter['meat_cal_name'];
          if (pendingAfter.containsKey('slot')) sub['slot'] = pendingAfter['slot'];
        }
      }
      if (_matcher.matchesAgainst(sub, live)) {
        left.remove(key);
        if ((key == 'meat_probe_on' ||
                key == 'meat_probe_cal_f' ||
                key == 'meat_probe_profile') &&
            !left.containsKey('meat_probe_on') &&
            !left.containsKey('meat_probe_cal_f') &&
            !left.containsKey('meat_probe_profile')) {
          left.remove('meat_probe');
        }
        if (key == 'meat_probe_curve' ||
            key == 'name' ||
            key == 'a' ||
            key == 'b' ||
            key == 'c') {
          left.remove('meat_probe_curve');
          left.remove('name');
          left.remove('a');
          left.remove('b');
          left.remove('c');
        }
        if (key == 'meat_cal_name' || key == 'slot') {
          left.remove('meat_cal_name');
          left.remove('slot');
        }
      }
    }
    if (left.isEmpty) {
      final ts = live['ts_ms'];
      if (ts is num) _cookEchoTs = ts.toInt();
      _pendingCook = null;
      _pendingCookBaseline = null;
      _cookHoldUntil = null;
    } else if (_cookHoldUntil != null && DateTime.now().isAfter(_cookHoldUntil!)) {
      // Hold ended without a matching ack: controller telemetry wins (panel edits).
      _pendingCook = null;
      _pendingCookBaseline = null;
      _cookHoldUntil = null;
    } else {
      _pendingCook = left;
    }
  }

  bool _cookHoldActive() {
    final until = _cookHoldUntil;
    return _pendingCook != null &&
        until != null &&
        DateTime.now().isBefore(until);
  }

  String _pLevelFromLiveJson(Map<String, dynamic> j, String fallback) {
    final pl = j['p_level'];
    if (pl is String && pl.isNotEmpty) return pl;
    final idx = j['p_index'];
    if (idx is num) {
      final i = idx.round().clamp(0, Cs1PotEntities.pLevels.length - 1);
      return Cs1PotEntities.pLevels[i];
    }
    return fallback;
  }

  DeviceState _paintCookHold(
    DeviceState painted,
    DeviceState previous,
    Map<String, dynamic> live,
  ) {
    _noteCookLive(live);
    final ts = live['ts_ms'];
    final tsMs = ts is num ? ts.toInt() : null;
    var next = painted;
    if (!_splitUnit &&
        _pendingCook == null &&
        _cookEchoTs != null &&
        tsMs != null &&
        tsMs < _cookEchoTs!) {
      next = next.copyWith(
        go: previous.go,
        cookMode: previous.cookMode,
        pLevel: previous.pLevel,
        setpointF: previous.setpointF,
        augerOn: previous.augerOn,
        hotrodOn: previous.hotrodOn,
        fanOn: previous.fanOn,
        manualAugerHold: previous.manualAugerHold,
      );
    }
    final pending = _pendingCook;
    if (pending == null || !_cookHoldActive()) return next;
    final mode = pending['cook_mode'];
    if (mode is String && mode.isNotEmpty) {
      next = next.copyWith(cookMode: mode);
    }
    if (pending['go'] is bool) {
      next = next.copyWith(go: pending['go'] as bool);
    } else if (mode == 'Heat' || mode == 'Smoke') {
      next = next.copyWith(go: true);
    } else if (mode == 'Off') {
      next = next.copyWith(go: false);
    }
    final pl = pending['p_level'];
    if (pl is String) next = next.copyWith(pLevel: pl);
    final sp = pending['setpoint_f'];
    if (sp is num) next = next.copyWith(setpointF: sp.toDouble());
    if (pending['manual_auger'] is bool) {
      final on = pending['manual_auger'] as bool;
      next = next.copyWith(augerOn: on, manualAugerHold: on);
    }
    if (pending['manual_hotrod'] is bool) {
      next = next.copyWith(hotrodOn: pending['manual_hotrod'] as bool);
    }
    if (pending['fan_on'] is bool) {
      next = next.copyWith(fanOn: pending['fan_on'] as bool);
    }
    if (pending['door_mode'] is bool) {
      final on = pending['door_mode'] as bool;
      next = next.copyWith(
        doorMode: on,
        doorLeftS: on ? (next.doorLeftS > 0 ? next.doorLeftS : 120) : 0,
        augerOn: on ? true : next.augerOn,
      );
    }
  final probeIdx = pending['meat_probe'];
  if (probeIdx is num) {
    final i = probeIdx.toInt() - 1;
    if (i >= 0 && i < 4) {
      final onList = List<bool>.from(next.meatProbeOn);
      final calList = List<double>.from(next.meatProbeCalF);
      while (onList.length < 4) {
        onList.add(false);
      }
      while (calList.length < 4) {
        calList.add(0);
      }
      if (pending['meat_probe_on'] is bool) {
        onList[i] = pending['meat_probe_on'] as bool;
      }
      if (pending['meat_probe_cal_f'] is num) {
        calList[i] = (pending['meat_probe_cal_f'] as num).toDouble();
      }
      List<int>? profiles;
      if (pending['meat_probe_profile'] is num) {
        profiles = List<int>.from(next.meatProbeProfile);
        while (profiles.length < 4) {
          profiles.add(0);
        }
        profiles[i] = (pending['meat_probe_profile'] as num).round();
      }
      next = next.copyWith(
        meatProbeOn: onList,
        meatProbeCalF: calList,
        meatProbeProfile: profiles,
      );
    }
  }
    final pendingCurve = pending['meat_probe_curve'];
    if (pendingCurve is num) {
      final slot = pendingCurve.toInt();
      if (slot >= 0 && slot < 4) {
        final curves = List<MeatProbeCurve>.from(next.meatProbeCurves);
        while (curves.length < 4) {
          curves.add(const MeatProbeCurve());
        }
        double numOf(String key) {
          final v = pending[key];
          return v is num ? v.toDouble() : 0;
        }

        curves[slot] = MeatProbeCurve(
          name: pending['name']?.toString() ?? '',
          a: numOf('a'),
          b: numOf('b'),
          c: numOf('c'),
        );
        next = next.copyWith(meatProbeCurves: curves);
      }
    }
    final pendingCal = pending['meat_cal_name'];
    final pendingCalSlot = pending['slot'];
    if (pendingCal is String && pendingCalSlot is num && !pending.containsKey('meat_probe_curve')) {
      final slot = pendingCalSlot.toInt();
      if (slot >= 0 && slot < 2) {
        final names = List<String>.from(next.meatCalNames);
        while (names.length < 2) {
          names.add(names.isEmpty ? 'Custom 1' : 'Custom 2');
        }
        names[slot] = pendingCal;
        next = next.copyWith(meatCalNames: names);
      }
    }
    if (pending['firepot_tc'] is bool) {
      next = next.copyWith(firepotTc: pending['firepot_tc'] as bool);
    }
    if (pending['cook_diag'] is bool) {
      next = next.copyWith(cookDiag: pending['cook_diag'] as bool);
    }
    final bright = pending['brightness_pct'];
    if (bright is num) next = next.copyWith(brightnessPct: bright.toDouble());
    final sleep = pending['backlight_sleep_min'];
    if (sleep is num) next = next.copyWith(backlightSleepMin: sleep.round());
    final tz = pending['tz_id'];
    if (tz is String) next = next.copyWith(tzId: tz);
    final relight = pending['relight_f'];
    if (relight is num) next = next.copyWith(relightF: relight.toDouble());
    final chamberCal = pending['chamber_cal_offset_f'];
    if (chamberCal is num) {
      next = next.copyWith(chamberCalOffsetF: chamberCal.toDouble());
    }
    if (pending['units_f'] is bool) {
      next = next.copyWith(unitsFahrenheit: pending['units_f'] as bool);
    }
    if (pending['theme_dark'] is bool) {
      next = next.copyWith(themeDark: pending['theme_dark'] as bool);
    }
    return next;
  }

  DeviceState _stateFromControllerCook() {
    final live = _lastCookLive;
    if (live == null) return state.value;
    var snap = state.value;
    if (live['go'] is bool) snap = snap.copyWith(go: live['go'] as bool);
    final mode = live['cook_mode'];
    if (mode is String && mode.isNotEmpty) snap = snap.copyWith(cookMode: mode);
    final pl = live['p_level'];
    if (pl is String && pl.isNotEmpty) snap = snap.copyWith(pLevel: pl);
    final sp = live['setpoint_f'];
    if (sp is num) snap = snap.copyWith(setpointF: sp.toDouble());
    return snap;
  }

  Future<void> _cookOverVpnWithRetries(
    Map<String, dynamic> fields,
    String timeoutMessage,
  ) async {
    for (var attempt = 1; attempt <= 5; attempt++) {
      if (_disposed) return;
      state.value = state.value.copyWith(
        statusMsg: 'VPN retry $attempt of 5',
        linkLabel: 'VPN retry $attempt of 5',
      );
      final opened = await _openTailnetMqtt();
      if (opened && _mqttLive) {
        await _cookViaMqtt(fields, timeoutMessage);
        return;
      }
    }
    throw Exception('Commands are unavailable');
  }

  Future<void> _loadPathPrefs() {
    return _pathPrefsFuture ??= _loadPathPrefsBody();
  }

  Future<void> _loadPathPrefsBody() async {
    final email = (await AppSetupStore.loadPortalEmail())?.trim() ?? '';
    _portalEmailConfigured = email.isNotEmpty;
    commandPath.value = CommandPathSettings(
      useBleForLocal: await AppSetupStore.loadUseBleForLocal(),
      remoteVpnCommands: await AppSetupStore.loadRemoteVpnCommands(),
      sendCookData: await AppSetupStore.loadSendCookData(),
      emailVerified: await AppSetupStore.loadEmailVerified(),
    );
    unawaited(refreshEmailVerifiedFromPortal());
    _publishLinkPaths();
    if (Platform.isIOS || Platform.isAndroid) {
      bindIosWifiForCookBle(_onIosWifiForCookBle);
    }
  }

  /// Phone Wi-Fi watch. A drop with the setting on brings the phone radio up
  /// before the existing cook-link handoff. Wi-Fi returning probes the LAN
  /// again and leaves the standby Bluetooth link connected.
  Future<void> _onIosWifiForCookBle(bool wifiUp, bool bleRadioReady) async {
    if (_disposed) return;
    if (!wifiUp && bleRadioReady) {
      _phoneBleAdapterOn = true;
      // A saved pairing is reused. This does not start a new pair request.
      _bleSecureFailed = false;
    } else if (!wifiUp && !bleRadioReady) {
      LinkTrace.instance.ble(
        'Wi-Fi down: phone Bluetooth radio is not on yet',
      );
    }
    final alreadyDown = _lastPhoneWifi == false;
    _notePhoneWifi(wifiUp);
    // A later resume can turn the radio on after Wi-Fi was already recorded
    // as down. That does not change the Wi-Fi flag, so start the cook link here.
    if (!wifiUp && bleRadioReady && alreadyDown && !_ble.isConnected) {
      _bleAutoNextAt = null;
      unawaited(_maybeAutoBle());
    }
  }

  DateTime? _lastEmailVerifyPortalFetch;
  DateTime? _lastGrillCloudEnablePushAt;
  bool? _lastPushedGrillCloudEnable;
  bool? _lastLiveCloudEn;
  var _grillCloudEnablePushBusy = false;

  /// After browser email confirm, local prefs may still say unverified until sign-in.
  Future<bool> refreshEmailVerifiedFromPortal() async {
    final email = (await AppSetupStore.loadPortalEmail())?.trim() ?? '';
    if (email.isEmpty) return false;
    if (!PortalHttpPolicy.due(_lastEmailVerifyPortalFetch)) {
      return commandPath.value.emailVerified;
    }
    _lastEmailVerifyPortalFetch = DateTime.now();
    final status = await PortalApi().fetchAccountStatus(email);
    if (status?.emailVerified == true) {
      noteEmailVerified(true);
      if (commandPath.value.cloudNote.contains('Confirm your email')) {
        commandPath.value = commandPath.value.copyWith(cloudNote: '');
      }
      return true;
    }
    return commandPath.value.emailVerified;
  }

  int _bleLocalPushGen = 0;
  DateTime? _bleLocalUserHoldUntil;
  var _bleLocalAdopted = false;

  /// First live status, and each later one, sets the Bluetooth switch from
  /// the controller. A tap the user just made is left alone for a few seconds.
  void _adoptBleLocalFromLive(Map<String, dynamic> j) {
    final on = _liveBoolField(j, 'ble_local');
    if (on == null || _disposed) return;
    final hold = _bleLocalUserHoldUntil;
    if (hold != null && DateTime.now().isBefore(hold)) return;
    final changed = commandPath.value.useBleForLocal != on;
    if (!changed && _bleLocalAdopted) return;
    _bleLocalAdopted = true;
    if (changed) {
      commandPath.value = commandPath.value.copyWith(useBleForLocal: on);
      unawaited(AppSetupStore.saveUseBleForLocal(on));
      _publishLinkPaths();
    }
    if (!on) {
      _bleActive = false;
      _bleStrongReads = 0;
      _bleWeakReads = 0;
      if (_ble.isConnected) {
        unawaited(_ble.disconnect());
      }
      return;
    }
    unawaited(_armBleForLocal());
  }

  /// Tell the controller to start or stop its Bluetooth radio. A newer call
  /// wins if the switch moves while a push is still going out.
  Future<void> _pushBleLocalToController() async {
    final gen = ++_bleLocalPushGen;
    await _loadPathPrefs();
    if (_disposed || gen != _bleLocalPushGen) return;
    final on = commandPath.value.useBleForLocal;
    if (_grillMqtt?.isConnected == true) {
      try {
        if (gen != _bleLocalPushGen) return;
        await _publishGrillCmd({'ble_local': on});
        LinkTrace.instance.mqtt('ble_local=$on');
      } catch (e) {
        LinkTrace.instance.mqtt('ble_local push failed: $e');
      }
    }
    if (_disposed || gen != _bleLocalPushGen) return;
    if (_ble.isConnected) {
      try {
        await _ble.sendCfg('BLE_LOCAL', on ? 'on' : 'off');
      } catch (_) {}
    }
  }

  /// Switch on: phone radio on, then the standby cook link. Cook traffic
  /// stays on Wi-Fi until that radio is down.
  Future<void> _armBleForLocal() async {
    if (_disposed || !commandPath.value.useBleForLocal) return;
    var radioOn = await waitForPhoneBluetoothRadio();
    if (_disposed || !commandPath.value.useBleForLocal) return;
    if (!radioOn) radioOn = await bleAdapterIsOn();
    _phoneBleAdapterOn = radioOn;
    if (!radioOn) {
      LinkTrace.instance.ble('Bluetooth radio stayed off');
      return;
    }
    LinkTrace.instance.path(
      'Bluetooth when Wi-Fi is down: phone radio on, opening standby link',
    );
    _bleAutoNextAt = null;
    await _maybeAutoBle();
  }

  Future<void> setUseBleForLocal(bool on) async {
    await _loadPathPrefs();
    _bleLocalUserHoldUntil = DateTime.now().add(const Duration(seconds: 4));
    _bleLocalAdopted = true;
    await AppSetupStore.saveUseBleForLocal(on);
    commandPath.value = commandPath.value.copyWith(useBleForLocal: on);
    _bleSecureFailed = false;
    _publishLinkPaths();
    await _pushBleLocalToController();
    if (!commandPath.value.useBleForLocal) {
      _bleActive = false;
      _bleStrongReads = 0;
      _bleWeakReads = 0;
      if (_ble.isConnected) {
        try {
          await _ble.disconnect();
        } catch (_) {}
      }
      _publishLinkPaths();
      return;
    }
    allowPhoneBluetoothEnablePrompt();
    _bleAutoNextAt = null;
    unawaited(_armBleForLocal());
  }

  /// Turn on Bluetooth when Wi-Fi is down and wait until the controller
  /// reports the radio on. The Wi-Fi change then stays on that Bluetooth link.
  Future<bool> enableBluetoothForWifiChange() async {
    await _loadPathPrefs();
    allowPhoneBluetoothEnablePrompt();
    _bleLocalUserHoldUntil = DateTime.now().add(const Duration(seconds: 16));
    if (!commandPath.value.useBleForLocal) {
      if (_grillMqtt?.isConnected != true) {
        LinkTrace.instance.mqtt(
          'ble_local Wi-Fi change needs the current Wi-Fi link',
        );
        return false;
      }
      await setUseBleForLocal(true);
    } else {
      await _pushBleLocalToController();
      unawaited(_armBleForLocal());
    }
    _bleLocalUserHoldUntil = DateTime.now().add(const Duration(seconds: 16));
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      if (_disposed) return false;
      final live = _grillMqtt?.live;
      if (live != null && _liveBoolField(live, 'ble_local') == true) {
        LinkTrace.instance.mqtt('ble_local on for Wi-Fi change');
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final live = _grillMqtt?.live;
    final on = live != null && _liveBoolField(live, 'ble_local') == true;
    if (!on) {
      LinkTrace.instance.mqtt('ble_local did not come on for Wi-Fi change');
    }
    return on;
  }

  Future<void> _syncGrillRemoteVpnFlag(bool on) async {
    if (!_ble.isConnected) return;
    try {
      await _ble.sendCfg('REMOTE_VPN', on ? 'on' : 'off');
    } catch (_) {
      // Grill may be out of range; phone policy still applies locally.
    }
  }

  Future<void> setRemoteVpnCommands(bool on) async {
    await _loadPathPrefs();
    await AppSetupStore.saveRemoteVpnCommands(on);
    commandPath.value = commandPath.value.copyWith(remoteVpnCommands: on);
    if (_grillMqtt?.isConnected == true) {
      try {
        await _publishGrillCmd({'remote_vpn': on});
      } catch (e) {
        LinkTrace.instance.mqtt('remote_vpn push failed: $e');
      }
    }
    if (on) {
      _kickPhoneTunnel();
      unawaited(_syncGrillRemoteVpnFlag(true));
    } else {
      unawaited(_syncGrillRemoteVpnFlag(false));
      final cur = state.value.linkLabel.trim();
      if (_linkLabelIsVpnAttempt(cur) ||
          cur.startsWith('Checking Tailnet') ||
          cur == remoteUnavailableLabel) {
        state.value = state.value.copyWith(
          linkLabel: remoteVpnCommandsOffLabel,
          statusMsg: '',
        );
      }
    }
    _publishLinkPaths();
  }

  /// Non-null when turning cook telemetry on needs Online portal sign-in first.
  Future<String?> sendCookDataEnableBlockReason() async {
    await _loadPathPrefs();
    final portalEmail = (await AppSetupStore.loadPortalEmail())?.trim() ?? '';
    if (portalEmail.isEmpty) {
      return 'portal';
    }
    if (!commandPath.value.emailVerified) {
      await refreshEmailVerifiedFromPortal();
    }
    if (!commandPath.value.emailVerified) {
      return 'email';
    }
    final prefs = await AppSetupStore.loadNetworkPrefs();
    final broker = prefs['mqttBroker']?.trim() ?? '';
    final mqttId = prefs['mqttId']?.trim() ?? '';
    if (broker.isEmpty || mqttId.isEmpty) {
      return 'portal';
    }
    return null;
  }

  Future<void> setSendCookData(bool on) async {
    await _loadPathPrefs();
    if (!on) {
      await AppSetupStore.saveSendCookData(false);
      commandPath.value = commandPath.value.copyWith(
        sendCookData: false,
        cloudNote: '',
      );
      LinkTrace.instance.cloud('Send cook data phone switch OFF');
      _publishLinkPaths();
      // Controller stops VPS publish; phone reader closes via path sync.
      unawaited(pushControllerCloudEnable(false, force: true));
      return;
    }
    final block = await sendCookDataEnableBlockReason();
    if (block != null) {
      final cloudNote = block == 'email'
          ? 'Confirm your email (link from signup mail), then open Online portal and sign in once.'
          : 'Complete Online portal sign-in so cloud MQTT creds are saved on this phone.';
      commandPath.value = commandPath.value.copyWith(
        sendCookData: false,
        cloudNote: cloudNote,
      );
      _publishLinkPaths();
      return;
    }
    await AppSetupStore.saveSendCookData(true);
    commandPath.value = commandPath.value.copyWith(
      sendCookData: true,
      cloudNote: '',
    );
    LinkTrace.instance.cloud('Send cook data phone switch ON');
    // Controller NVS enable must follow this switch (not phone reader alone).
    unawaited(pushControllerCloudEnable(true, force: true));
    unawaited(_ensureCloudStatus());
    _publishLinkPaths();
  }

  /// Drive the radio's cloud MQTT enable bit from the phone Send cook data switch.
  ///
  /// Prefer `mqtt_enable` alone when the radio already has enable on (or we
  /// recently pushed it). Full portal creds are only resent when enable is off
  /// on the radio so a wiped unit can recover — repeating creds was closing the
  /// cloud TLS session and flashing the cloud badge.
  Future<void> pushControllerCloudEnable(bool on, {bool force = false}) async {
    if (_disposed) return;
    if (_grillCloudEnablePushBusy) return;
    final now = DateTime.now();
    final last = _lastGrillCloudEnablePushAt;
    if (!force &&
        _lastPushedGrillCloudEnable == on &&
        last != null &&
        now.difference(last) < const Duration(seconds: 20)) {
      return;
    }
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(seconds: 8)) {
      return;
    }
    _grillCloudEnablePushBusy = true;
    try {
      var sent = false;
      final radioAlreadyOn = _lastLiveCloudEn == true;
      final needFullCreds = on && !radioAlreadyOn && _lastPushedGrillCloudEnable != true;
      if (needFullCreds) {
        final creds = await _grillPortalMqttCreds();
        if (creds != null) {
          try {
            await pushGrillPortalCloudCreds(
              creds,
              options: PortalSmokerPush.signInPush,
            );
            sent = true;
            LinkTrace.instance.cloud(
              'controller cloud enable ON (portal creds + enable)',
            );
          } catch (e) {
            LinkTrace.instance.cloud(
              'controller cloud creds push failed, trying mqtt_enable: $e',
            );
          }
        }
      }
      if (!sent) {
        if (_grillMqtt?.isConnected == true) {
          await _grillMqtt!.publishCmd({'mqtt_enable': on});
          sent = true;
          LinkTrace.instance.cloud(
            'controller mqtt_enable=$on (LAN MQTT)',
          );
        } else if (_ble.isConnected) {
          await _ble.sendCfg('MQTT_ENABLE', on ? '1' : '0');
          sent = true;
          LinkTrace.instance.cloud(
            'controller MQTT_ENABLE ${on ? 1 : 0} (BLE)',
          );
        }
      }
      if (sent) {
        _lastGrillCloudEnablePushAt = now;
        _lastPushedGrillCloudEnable = on;
      } else {
        LinkTrace.instance.cloud(
          'controller cloud enable=$on not sent (no LAN/BLE path)',
        );
      }
    } catch (e) {
      LinkTrace.instance.cloud('controller cloud enable push failed: $e');
    } finally {
      _grillCloudEnablePushBusy = false;
    }
  }

  static const _controllerLoginRefusedNote =
      'The portal refused this controller\'s sign-in. '
      'Sign in under Settings, Online portal.';
  DateTime? _lastLoginRepairAt;
  bool _loginRepairBusy = false;

  /// The controller reports `cloud_login_bad` when the portal or its broker
  /// refused the user and password it holds. Fetch the login the portal has
  /// for this controller and send it again. If that cannot be done, say so on
  /// the Send cook data row.
  void _maybeRepairControllerCloudLogin(Map<String, dynamic> j) {
    final bad = _liveBoolField(j, 'cloud_login_bad');
    if (bad == null) return;
    if (!bad) {
      if (commandPath.value.cloudNote == _controllerLoginRefusedNote) {
        commandPath.value = commandPath.value.copyWith(cloudNote: '');
        LinkTrace.instance.cloud('controller portal login accepted');
      }
      return;
    }
    if (_loginRepairBusy) return;
    final now = DateTime.now();
    final last = _lastLoginRepairAt;
    if (last != null && now.difference(last) < const Duration(seconds: 60)) {
      return;
    }
    final liveId = j['device_id']?.toString().trim() ?? '';
    _lastLoginRepairAt = now;
    _loginRepairBusy = true;
    unawaited(() async {
      try {
        final id = await _activePortalDeviceId();
        // Only the selected controller, and only when it is the one talking.
        if (id == null || !ControllerCommandGate.matches(id, liveId)) return;
        LinkTrace.instance.cloud('controller $id: portal refused its login');
        final session = await SecurePrefs.readPortalSession();
        Map<String, dynamic>? creds;
        if (session != null && session.isNotEmpty) {
          creds = await _grillPortalMqttCreds();
        }
        if (creds == null) {
          commandPath.value = commandPath.value.copyWith(
            cloudNote: _controllerLoginRefusedNote,
          );
          LinkTrace.instance.cloud(
            'controller $id: login not repaired (portal not reached or not signed in)',
          );
          return;
        }
        await pushGrillPortalCloudCreds(
          creds,
          options: PortalSmokerPush.signInPush,
        );
        LinkTrace.instance.cloud('controller $id: portal login sent again');
      } catch (e) {
        commandPath.value = commandPath.value.copyWith(
          cloudNote: _controllerLoginRefusedNote,
        );
        LinkTrace.instance.cloud('controller login repair failed: $e');
      } finally {
        _loginRepairBusy = false;
        _publishLinkPaths();
      }
    }());
  }

  /// If live `cloud_en` disagrees with Send cook data, push the phone preference.
  void _maybeResyncControllerCloudEnable(Map<String, dynamic> j) {
    final want = commandPath.value.sendCookData;
    final en = _liveBoolField(j, 'cloud_en');
    if (en == null) return;
    _lastLiveCloudEn = en;
    if (en == want) {
      _lastPushedGrillCloudEnable = want;
      return;
    }
    // Off on the phone and enable missing/false: leave alone until user turns on.
    if (!want && en == false) return;
    if (want) {
      unawaited(() async {
        if (await sendCookDataEnableBlockReason() != null) return;
        await pushControllerCloudEnable(true);
      }());
      return;
    }
    unawaited(pushControllerCloudEnable(want));
  }

  void noteEmailVerified(bool on) {
    commandPath.value = commandPath.value.copyWith(emailVerified: on);
    unawaited(AppSetupStore.saveEmailVerified(on));
    _publishLinkPaths();
  }

  void _onCloudLive(Map<String, dynamic> j) {
    if (_disposed) return;
    final localCook = _phoneLanWifiActive ||
        _lanCookLive ||
        (commandPath.value.useBleForLocal && _bleLinkLive);
    _noteCloudMetaLanIp(j);
    // Recompute first: this message can be the one that starts cloud view.
    _publishLinkPaths();
    final cloudView = state.value.cloudViewLive;
    if ((localCook && !cloudView) || state.value.grillDataLive) {
      // Chamber and fire stay on LAN/BLE `cst/live`. Cloud only updates probes.
      var next = state.value;
      var changed = false;
      if (!next.cloudConnected) {
        next = next.copyWith(cloudConnected: true);
        changed = true;
      }
      final probes = _probesCloudFromLive(j);
      if (probes != null && !_sameCloudProbes(next.probesCloud, probes)) {
        next = next.copyWith(probesCloud: probes);
        changed = true;
      }
      if (changed) {
        state.value = next;
        _publishLinkPaths();
      }
      return;
    }
    if (!_cloudDownlinkWanted) return;
    final cur = state.value;
    double? numOf(String key) {
      final v = j[key];
      return v is num ? v.toDouble() : null;
    }
    final chamber = numOf('chamber_f') ?? numOf('temp_f') ?? numOf('pit_f');
    // Cloud temps carry the fire pot as Celsius in tc_c, plus firepot_tc.
    // Control draws that line only when the sensor flag is on.
    final fireSensor = portalFirepotSensor(j);
    final firepot = _cookTempF(portalFirepotF(j));
    var next = cur.copyWith(
      cloudConnected: true,
      go: j['go'] is bool ? j['go'] as bool : cur.go,
      cookMode: j['cook_mode'] is String ? j['cook_mode'] as String : cur.cookMode,
      pLevel: j['p_level'] is String ? j['p_level'] as String : cur.pLevel,
      setpointF: numOf('setpoint_f') ?? cur.setpointF,
      applyChamberF: chamber != null,
      applyFirepotF: fireSensor != null,
      chamberF: _cookTempF(chamber),
      firepotF: fireSensor == false ? null : firepot,
      firepotTc: fireSensor ?? cur.firepotTc,
      statusMsg: j['status_msg'] is String ? j['status_msg'] as String : cur.statusMsg,
      pelletTofEnabled: j['pellet_tof_enabled'] is bool
          ? j['pellet_tof_enabled'] as bool
          : cur.pelletTofEnabled,
      pelletSensorInstalled: pelletSensorFlag(j) ?? cur.pelletSensorInstalled,
      applyPelletReading: j.containsKey('pellet_level_pct') ||
          j.containsKey('pellet_distance_mm'),
      pelletPct: () {
        if (!j.containsKey('pellet_level_pct')) return cur.pelletPct;
        final v = numOf('pellet_level_pct');
        return v != null && v >= 0 ? v : null;
      }(),
      pelletDistanceMm: () {
        if (!j.containsKey('pellet_distance_mm')) return cur.pelletDistanceMm;
        final v = numOf('pellet_distance_mm');
        return v != null && v >= 0 && v < 8190 ? v : null;
      }(),
    );
    if (j['kind'] == 'meta') {
      final fw = j['fw'];
      if (fw is Map && fw['s3'] is String) {
        final ver = (fw['s3'] as String).trim();
        if (ver.isNotEmpty && ver != 'unknown') {
          next = next.copyWith(firmwareVersion: ver);
        }
      }
      next = _applyLiveFirmwareFields(next, j);
    } else {
      next = _applyLiveFirmwareFields(next, j);
    }
    next = _applyProbeMqttFold(next, j);
    state.value = _keepSetpointReadback(
      _applyRecipeLive(_paintCookHold(next, cur, j), j),
      j,
    );
    _publishLinkPaths();
    final alert = CookAlert.fromLive(j['alert']);
    if (alert != null) {
      final recipeReady = j['recipe'] is Map ||
          state.value.recipeStatus.trim().isNotEmpty;
      if (alert.kind != 'recipe' || recipeReady) {
        _takeCookAlertFromLive(j);
      }
    }
  }

  /// The controller reported a different LAN address on the cloud feed. In
  /// cloud view that is the address to try next.
  void _noteCloudMetaLanIp(Map<String, dynamic> j) {
    final net = j['net'];
    if (net is! Map) return;
    final raw = net['local_ip'];
    if (raw is! String) return;
    final ip = raw.trim();
    if (!LanHost.isIpv4(ip) || TailnetHost.isTailnetIpv4(ip)) return;
    if (ip == _cloudMetaLanIp) return;
    final first = _cloudMetaLanIp.isEmpty;
    _cloudMetaLanIp = ip;
    if (_localCookPathUp) return;
    final active = _activeControllerDeviceId.trim();
    if (active.isEmpty) return;
    unawaited(() async {
      final saved = await AppSetupStore.loadLastLanIpForActiveDevice();
      if (_disposed || (saved ?? '').trim() == ip) return;
      if (_activeControllerDeviceId.trim() != active) return;
      await AppSetupStore.saveLastLanIp(ip, deviceId: active);
      LinkTrace.instance.path(
        'cloud meta: controller LAN address $ip${first ? '' : ' (changed)'}',
      );
      await _cloudViewRetest(now: true);
    }());
  }

  bool _sameCloudProbes(ProbesCloudMqtt a, ProbesCloudMqtt b) {
    String sig(List<LiveProbeReading> rows) =>
        rows.map((e) => '${e.id}:${e.tempF}').join('|');
    return a.meaterLinked == b.meaterLinked &&
        a.thermoworksLinked == b.thermoworksLinked &&
        a.fireboardLinked == b.fireboardLinked &&
        a.typhurLinked == b.typhurLinked &&
        sig(a.meaterProbes) == sig(b.meaterProbes) &&
        sig(a.thermoworksProbes) == sig(b.thermoworksProbes) &&
        sig(a.fireboardProbes) == sig(b.fireboardProbes) &&
        sig(a.typhurProbes) == sig(b.typhurProbes);
  }

  bool get _cloudDownlinkWanted => PhoneLinkPolicy.cloudDownlinkWanted(
        appForeground: _appForeground,
        sendCookData: commandPath.value.sendCookData,
        emailVerified: commandPath.value.emailVerified,
        lanCookLive: _lanCookLive,
        bleCookLive: commandPath.value.useBleForLocal && _bleLinkLive,
        refreshHold: _cloudRefreshHold,
      );

  /// App open or backgrounded. Cloud MQTT drops as soon as the app is not open.
  void setAppForeground(bool on) {
    _appForeground = on;
    if (!on) {
      _cloudRefreshHold = false;
      unawaited(_closeCloudMqtt());
      return;
    }
    _noteCloudSessionNeed();
  }

  void _noteCloudSessionNeed() {
    if (_disposed) return;
    if (_cloudSyncing || _cloudSyncScheduled) {
      _cloudSyncDirty = true;
      return;
    }
    _cloudSyncScheduled = true;
    unawaited(Future<void>.microtask(() async {
      _cloudSyncScheduled = false;
      await _syncCloudSession();
    }));
  }

  Future<void> _syncCloudSession() async {
    if (_disposed || _cloudRefreshHold) return;
    if (_cloudSyncing) {
      _cloudSyncDirty = true;
      return;
    }
    _cloudSyncing = true;
    try {
      if (!_cloudDownlinkWanted) {
        await _closeCloudMqtt();
      } else {
        await _ensureCloudStatus();
      }
    } finally {
      _cloudSyncing = false;
    }
    if (_cloudSyncDirty && !_disposed && !_cloudRefreshHold) {
      _cloudSyncDirty = false;
      _noteCloudSessionNeed();
    }
  }

  Future<void> _closeCloudMqtt() async {
    final mqtt = _cloudMqtt;
    if (mqtt == null) return;
    if (!mqtt.isConnected && !_cloudBusy) return;
    LinkTrace.instance.cloud('phone cloud reader closing');
    await mqtt.close();
    if (_disposed) return;
    if (state.value.cloudConnected) {
      state.value = state.value.copyWith(cloudConnected: false);
    }
  }

  /// Dial the active profile's known LAN IPv4 (avoids iOS `.local` failures).
  Future<bool> _connectActiveLanIpv4IfKnown({bool fastResolve = false}) async {
    if (_disposed) return false;
    final id = _activeControllerDeviceId.trim();
    if (id.isEmpty) return false;
    final ip = await ControllerRegistry.instance.resolveLanIpv4ForRelink(
      id,
      fastSwitch: fastResolve,
    );
    if (ip == null || !LanHost.isIpv4(ip) || TailnetHost.isTailnetIpv4(ip)) {
      return false;
    }
    if (_splitUnit) {
      if (_mqttLive && (_grillMqtt?.boundHost ?? '').trim() == ip) return true;
      if (_splitWsInBackoff()) return _mqttLive;
      try {
        await connectManualIpv4(ip);
        return _mqttLive;
      } catch (e) {
        _splitWsNoteConnectFailed('active LAN link $ip failed: $e');
        return false;
      }
    }
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (_mqttLive && _grillMqttOnHomeBroker && bound == ip) {
      return true;
    }
    try {
      await connectManualIpv4(ip);
      return _grillMqttOnHomeBroker;
    } catch (e) {
      LinkTrace.instance.mqtt('active LAN $ip failed: $e');
      return false;
    }
  }

  /// On home Wi-Fi, cook data must use the grill LAN broker (:1883), not tailnet.
  Future<bool> _preferHomeLanMqttWhenOnWifi() async {
    if (_disposed || !await PhoneWifiInfo.hasLanWifiIpv4()) return false;
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (_mqttLive && !TailnetHost.isTailnetIpv4(bound)) {
      return true;
    }
    final now = DateTime.now();
    final next = _homeLanPreferNextAt;
    if (next != null && now.isBefore(next)) {
      return false;
    }
    _homeLanPreferNextAt = now.add(const Duration(seconds: 20));
    if (_mqttLive && TailnetHost.isTailnetIpv4(bound)) {
      LinkTrace.instance.path(
        'home Wi-Fi: leaving tailnet MQTT for LAN broker',
      );
      await _grillMqtt?.close();
    }
    if (await _connectActiveLanIpv4IfKnown()) return true;
    if (await _openSavedLanMqtt()) return true;
    try {
      await _openGrillMqtt();
    } catch (e) {
      LinkTrace.instance.mqtt('home LAN prefer failed: $e');
      return false;
    }
    return _grillMqttOnHomeBroker;
  }

  /// Manual refresh. Reaches the grill on Wi-Fi, VPN, or BLE so it uploads now,
  /// then reads the cloud broker once even if that stream is otherwise off.
  Future<String> refreshCloudNow() async {
    if (_disposed) return 'App is closing';
    if (await PhoneWifiInfo.hasLanWifiIpv4()) {
      await ensureHomeControllerLive();
      await _preferHomeLanMqttWhenOnWifi();
      for (var i = 0; i < 8 && !_disposed; i++) {
        if (state.value.grillDataLive) break;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      if (state.value.grillDataLive) {
        return 'Controller data refreshed on Wi-Fi';
      }
    }
    var askedGrill = false;
    if (_grillMqtt?.isConnected == true) {
      try {
        _requireCommandTarget();
        await _grillMqtt!.publishCmd(const {'cloud_refresh': true});
        LinkTrace.instance.cloud('controller cloud refresh requested (LAN MQTT)');
        askedGrill = true;
      } catch (e) {
        LinkTrace.instance.cloud('controller cloud refresh cmd failed: $e');
      }
    } else if (_ble.isConnected) {
      try {
        await _ble.sendCommand('CFG CLOUD_REFRESH');
        LinkTrace.instance.cloud('controller cloud refresh requested (BLE)');
        askedGrill = true;
      } catch (e) {
        LinkTrace.instance.cloud('controller cloud refresh BLE failed: $e');
      }
    }
    if (!commandPath.value.sendCookData || !commandPath.value.emailVerified) {
      if (askedGrill) {
        return 'Grill will upload after Send cook data is on and email is confirmed';
      }
      return 'Turn on Send cook data and confirm your email first';
    }
    var gotCloud = false;
    _cloudRefreshHold = true;
    try {
      await _ensureCloudStatus();
      await Future<void>.delayed(const Duration(seconds: 3));
      gotCloud = _cloudMqtt?.isConnected == true;
    } finally {
      _cloudRefreshHold = false;
      if (!_cloudDownlinkWanted) {
        await _closeCloudMqtt();
      }
    }
    if (askedGrill && gotCloud) {
      return 'Asked the grill for a fresh cloud reading';
    }
    if (askedGrill) {
      return 'Asked the grill to upload. The cloud broker did not answer';
    }
    if (gotCloud) {
      return 'Loaded the last cloud reading. The controller uploads in Heat or Smoke';
    }
    return 'Cloud broker did not answer';
  }

  bool get _cloudBackoffActive {
    final until = _cloudBackoffUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _resetCloudBackoff() {
    _cloudBackoffCapMs = 10000;
    _cloudBackoffUntil = null;
  }

  /// Spread cloud reconnects. Does not touch the LAN, BLE, or VPN cook sockets.
  void _armCloudBackoff() {
    if (_disposed || _cloudBackoffActive) return;
    final cap = _cloudBackoffCapMs.clamp(10000, 60000).toInt();
    final waitMs = max(1000, Random().nextInt(cap + 1));
    _cloudBackoffUntil = DateTime.now().add(Duration(milliseconds: waitMs));
    final doubled = cap * 2;
    _cloudBackoffCapMs = doubled > 60000 ? 60000 : doubled;
    LinkTrace.instance.cloud(
      'phone cloud reader backoff ${waitMs}ms (next cap ${_cloudBackoffCapMs}ms)',
    );
    Future<void>.delayed(Duration(milliseconds: waitMs), () {
      if (_disposed) return;
      _noteCloudSessionNeed();
    });
  }

  void _cloudLoginOnce(String line) {
    if (line == _cloudLoginNote) return;
    _cloudLoginNote = line;
    LinkTrace.instance.cloud(line);
  }

  /// VPS read login for [deviceId]. The portal answer wins. A saved login is
  /// used only when it is this controller's app user. The local controller
  /// login is never sent to the VPS.
  Future<(String, String)?> _cloudReaderLogin(String deviceId) async {
    try {
      final fresh = await PortalApi().fetchCloudAppReaderCreds(deviceId);
      final user = fresh?['app_mqtt_username']?.toString().trim() ?? '';
      final pass = fresh?['app_mqtt_password']?.toString() ?? '';
      if (PhoneLinkPolicy.isCloudAppReaderUser(user, deviceId) &&
          pass.isNotEmpty) {
        await AppSetupStore.saveCloudAppCreds(
          username: user,
          password: pass,
          deviceId: deviceId,
        );
        _cloudLoginNote = '';
        return (user, pass);
      }
    } catch (e) {
      _cloudLoginOnce('cloud app login fetch failed: $e');
    }
    final saved = await AppSetupStore.loadCloudAppCredsForDevice(deviceId);
    if (saved != null &&
        PhoneLinkPolicy.isCloudAppReaderUser(saved.$1, deviceId)) {
      return saved;
    }
    _cloudLoginOnce(
      'phone cloud reader has no VPS read login for $deviceId. '
      'The controller local login is not used on the cloud broker.',
    );
    return null;
  }

  Future<void> _ensureCloudStatus() async {
    if (_cloudBusy || _disposed) return;
    if (!commandPath.value.sendCookData || !commandPath.value.emailVerified) {
      return;
    }
    if (!_cloudRefreshHold && !_cloudDownlinkWanted) return;
    if (_cloudBackoffActive) return;
    final prefs = await AppSetupStore.loadNetworkPrefs();
    var deviceId = _activeControllerDeviceId.trim();
    if (deviceId.isEmpty) deviceId = prefs['mqttId']?.trim() ?? '';
    deviceId = LanHost.normalizeDeviceId(deviceId) ?? deviceId;
    final broker = prefs['mqttBroker']?.trim() ?? '';
    if (broker.isEmpty || deviceId.isEmpty) return;
    final port = int.tryParse(prefs['mqttPort'] ?? '') ?? 8884;
    _cloudBusy = true;
    try {
      final creds = await _cloudReaderLogin(deviceId);
      if (creds == null || _disposed) return;
      _cloudMqtt ??= GrillMqtt(
        onLive: _onCloudLive,
        onSessionLost: _armCloudBackoff,
        traceAsCloud: true,
      );
      _cloudMqtt!.setCredentials(creds.$1, creds.$2);
      // Same install id as the grill socket. Clean session stays on so a
      // backgrounded app does not queue QoS 1 telemetry on the VPS.
      _cloudMqtt!.bindClientId(await AppSetupStore.lanMqttClientId());
      if (_cloudMqtt!.isConnected) return;
      final topic = 'smoker/$deviceId/telemetry/#';
      LinkTrace.instance.cloud(
        'phone cloud reader opening $broker:$port subscribe $topic',
      );
      await _cloudMqtt!.connect(
        broker,
        port: port,
        tls: true,
        subscribeTopic: topic,
        socketTimeout: const Duration(seconds: 12),
        connackTimeout: const Duration(seconds: 12),
      );
      _resetCloudBackoff();
      if (!_cloudRefreshHold && !_cloudDownlinkWanted) {
        await _closeCloudMqtt();
        return;
      }
      _publishLinkPaths();
      schedulePortalVersionCheckIfReady(force: true);
    } catch (e) {
      _armCloudBackoff();
      LinkTrace.instance.cloud('phone cloud reader failed: $e');
    } finally {
      _cloudBusy = false;
    }
  }

  void _applyOptimisticCookFields(Map<String, dynamic> fields) {
    if (_disposed) return;
    var next = state.value;
    final mode = fields['cook_mode'];
    if (mode is String && (mode == 'Heat' || mode == 'Smoke')) {
      next = next.copyWith(cookMode: mode, go: true);
    }
    if (fields['go'] is bool) {
      final off = fields['go'] as bool == false;
      next = next.copyWith(
        go: fields['go'] as bool,
        cookMode: off ? 'Off' : next.cookMode,
      );
    }
    final pl = fields['p_level'];
    if (pl is String && Cs1PotEntities.pLevels.contains(pl)) {
      next = next.copyWith(pLevel: pl);
    }
    final sp = fields['setpoint_f'];
    if (sp is num) {
      next = next.copyWith(setpointF: sp.toDouble());
    }
    if (fields['fan_on'] is bool) {
      next = next.copyWith(fanOn: fields['fan_on'] as bool);
    }
    if (fields['manual_hotrod'] is bool) {
      next = next.copyWith(hotrodOn: fields['manual_hotrod'] as bool);
    }
    if (fields['manual_auger'] is bool) {
      final on = fields['manual_auger'] as bool;
      next = next.copyWith(manualAugerHold: on, augerOn: on);
    }
    if (fields.containsKey('prime_active')) {
      next = next.copyWith(primeActive: fields['prime_active'] == true);
    }
    if (fields['door_mode'] is bool) {
      final on = fields['door_mode'] as bool;
      next = next.copyWith(
        doorMode: on,
        doorLeftS: on ? 120 : 0,
        augerOn: on ? true : next.augerOn,
      );
    }
    if (fields['firepot_tc'] is bool) {
      next = next.copyWith(firepotTc: fields['firepot_tc'] as bool);
    }
    if (fields['cook_diag'] is bool) {
      next = next.copyWith(cookDiag: fields['cook_diag'] as bool);
    }
    final probe = fields['meat_probe'];
    if (probe is num) {
      final i = probe.toInt() - 1;
      if (i >= 0 && i < 4) {
        final onList = List<bool>.from(next.meatProbeOn);
        final calList = List<double>.from(next.meatProbeCalF);
        while (onList.length < 4) {
          onList.add(false);
        }
        while (calList.length < 4) {
          calList.add(0);
        }
        if (fields['meat_probe_on'] is bool) {
          onList[i] = fields['meat_probe_on'] as bool;
        }
        if (fields['meat_probe_cal_f'] is num) {
          calList[i] = (fields['meat_probe_cal_f'] as num).toDouble().clamp(-50, 50);
        }
        List<int>? profiles;
        if (fields['meat_probe_profile'] is num) {
          profiles = List<int>.from(next.meatProbeProfile);
          while (profiles.length < 4) {
            profiles.add(0);
          }
          profiles[i] = (fields['meat_probe_profile'] as num).round();
        }
        next = next.copyWith(
          meatProbeOn: onList,
          meatProbeCalF: calList,
          meatProbeProfile: profiles,
        );
      }
    }
    final curveSlot = fields['meat_probe_curve'];
    if (curveSlot is num) {
      final slot = curveSlot.toInt();
      if (slot >= 0 && slot < 4) {
        final curves = List<MeatProbeCurve>.from(next.meatProbeCurves);
        while (curves.length < 4) {
          curves.add(const MeatProbeCurve());
        }
        final name = fields['name']?.toString() ?? '';
        double numOf(String key) {
          final v = fields[key];
          return v is num ? v.toDouble() : 0;
        }
        curves[slot] = MeatProbeCurve(
          name: name,
          a: numOf('a'),
          b: numOf('b'),
          c: numOf('c'),
        );
        var profiles = List<int>.from(next.meatProbeProfile);
        if (name.trim().isEmpty) {
          for (var i = 0; i < profiles.length; i++) {
            if (profiles[i] == 7 + slot) profiles[i] = 0;
          }
        }
        next = next.copyWith(meatProbeCurves: curves, meatProbeProfile: profiles);
      }
    }
    final calName = fields['meat_cal_name'];
    final calSlot = fields['slot'];
    if (calName is String && calSlot is num && !fields.containsKey('meat_probe_curve')) {
      final slot = calSlot.toInt();
      if (slot >= 0 && slot < 2) {
        final names = List<String>.from(next.meatCalNames);
        while (names.length < 2) {
          names.add(names.isEmpty ? 'Custom 1' : 'Custom 2');
        }
        names[slot] = calName;
        next = next.copyWith(meatCalNames: names);
      }
    }
    state.value = next;
  }

  /// BLE data path: cook verbs on the GATT command characteristic. Returns false
  /// when a field has no BLE verb (caller uses MQTT). Ack = BLE status match.
  Future<bool> _cookViaBle(
    Map<String, dynamic> fields,
    String timeoutMessage,
  ) async {
    _requireCommandTarget();
    if (!BleCookBridge.canHandleOnBle(fields)) return false;
    if (fields.containsKey('go') ||
        fields.containsKey('cook_mode') ||
        fields.containsKey('p_level')) {
      await _ble.readStatusFromCharacteristic();
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    final ackWant = _cookAckWant(fields);
    final cmds = BleCookBridge.commandsFor(fields, _stateFromControllerCook());
    if (cmds.isEmpty) {
      final live = _lastCookLive;
      return live != null && _matcher.matchesAgainst(ackWant, live);
    }
    final needsLongAck = fields.containsKey('go') ||
        fields.containsKey('cook_mode') ||
        fields.containsKey('p_level');
    for (final verb in cmds) {
      LinkTrace.instance.cmdOut('BLE', verb);
      await _ble.sendCommand(verb);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await _ble.readStatusFromCharacteristic();
    }
    final deadline = DateTime.now().add(
      _cookFieldSticks(fields)
          ? SmokerAck.modeStick
          : needsLongAck
              ? const Duration(seconds: 6)
              : SmokerAck.bleSettleWindow,
    );
    var polls = 0;
    while (DateTime.now().isBefore(deadline)) {
      final live = _lastCookLive;
      if (fields['firepot_tc'] == true && _firepotEnableRefused(live)) {
        throw Exception('Firepot sensor fault');
      }
      if (live != null && _matcher.matchesAgainst(ackWant, live)) {
        LinkTrace.instance.ble('cmd ack ok (BLE) $fields');
        return true;
      }
      await Future<void>.delayed(SmokerAck.blePollInterval);
      polls++;
      if (polls.isOdd) {
        await _ble.readStatusFromCharacteristic();
      }
    }
    throw Exception(timeoutMessage);
  }

  /// VPN session talks to the broker on the controller at its tailnet address.
  Future<bool> _connectMqttOnly() async {
    await _ensureGrillMqtt();
    if (!_mqttLive || _disposed) return false;
    _markBrokerPath(_grillMqtt?.boundHost ?? _host);
    startBackgroundReconnect();
    return true;
  }

  /// One mDNS lookup of the saved controller name. Used only after a stored
  /// IPv4 dial fails, so a new DHCP address can replace the stored one.
  Future<String?> _mdnsLanIpv4Once() async {
    final raw = _host.trim().isEmpty ? state.value.lanHostname : _host;
    final name = LanHost.normalizeDisplay(raw) ?? raw.trim();
    if (name.isEmpty ||
        LanHost.isIpv4(name) ||
        TailnetHost.isTailnetIpv4(name)) {
      return null;
    }
    final resolved = await TailscalePlatform.resolveLanIpv4(name);
    if (resolved != null &&
        LanHost.isIpv4(resolved) &&
        !TailnetHost.isTailnetIpv4(resolved)) {
      return resolved.trim();
    }
    return null;
  }

  /// Prefer saved IPv4; on iOS resolve `.local` via native mDNS before MQTT dial.
  Future<String?> _lastLanIpForConnect(
    String savedHost, {
    bool ignoreStoredLanIp = false,
  }) async {
    if (!ignoreStoredLanIp) {
      final stored =
          (await AppSetupStore.loadLastLanIpForActiveDevice())?.trim() ?? '';
      if (LanHost.isIpv4(stored) && !TailnetHost.isTailnetIpv4(stored)) {
        return stored;
      }
    }
    final display = LanHost.normalizeDisplay(savedHost) ?? savedHost.trim();
    if (display.isEmpty) return null;
    final resolved = await TailscalePlatform.resolveLanIpv4(display);
      if (resolved != null && LanHost.isIpv4(resolved)) {
      final active = _activeControllerDeviceId.trim();
      final profileHost =
          ControllerRegistry.instance.activeProfile?.lanHost?.trim() ?? '';
      if (active.isNotEmpty &&
          (LanHost.deviceIdsMatch(active, display) ||
              (profileHost.isNotEmpty &&
                  LanHost.deviceIdsMatch(profileHost, display)))) {
        await AppSetupStore.saveLastLanIp(resolved, deviceId: active);
        unawaited(
          ControllerRegistry.instance.noteDiscoveredLanIp(active, resolved),
        );
      }
      return resolved;
    }
    return null;
  }

  Future<void> _rememberBrokerIp(String ip) async {
    if (LanHost.isIpv4(_manualIp)) {
      _writeHost = _manualIp;
      return;
    }
    _writeHost = ip;
    state.value = state.value.copyWith(wifiIp: ip);
  }

  /// Home Wi-Fi: prime Local Network, dial saved IPv4, wait for cst/live.
  Future<void> ensureHomeControllerLive({bool extendedWait = false}) async {
    if (_disposed || _demoPaused) return;
    await TailscalePlatform.primeLocalNetwork();
    await ControllerRegistry.instance.ensureLoaded();
    await _refreshPhoneRadios();
    if (!await PhoneWifiInfo.hasLanWifiIpv4()) return;
    if (_activeControllerDeviceId.isEmpty) {
      final id = ControllerRegistry.instance.activeDeviceId;
      if (id != null && id.isNotEmpty) {
        _activeControllerDeviceId =
            LanHost.normalizeDeviceId(id) ?? id.trim();
      }
    }
    if (LanHost.isSplitRadioId(_activeControllerDeviceId) ||
        LanHost.isSplitRadioId(_host)) {
      applyTwoCpuDiscovery(splitMcu: true);
    }
    if (!_mqttLive || !_grillMqttOnHomeBroker) {
      if (!await _connectActiveLanIpv4IfKnown()) {
        if (!await _openSavedLanMqtt()) {
          try {
            await _openGrillMqtt();
          } catch (e) {
            LinkTrace.instance.mqtt('ensureHomeControllerLive: $e');
          }
        }
      }
    }
    final ticks = extendedWait ? 75 : 30;
    for (var i = 0; i < ticks && !_disposed; i++) {
      final snap = _grillMqtt?.live;
      if (snap != null && _liveJsonHasValidCookTelemetry(snap)) {
        _onGrillLive(Map<String, dynamic>.from(snap));
        if (state.value.grillDataLive) return;
      }
      if (_mqttLive && _grillMqttOnHomeBroker) {
        _publishLinkPaths();
        if (state.value.grillDataLive) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  /// Connect only to an address typed on the phone. Bluetooth and mDNS are not used.
  Future<void> connectManualIpv4(String ip) async {
    final t = ip.trim();
    if (!LanHost.isIpv4(t)) {
      throw ArgumentError('Enter an IPv4 address like 192.168.1.157');
    }
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (_mqttLive && bound == t) {
      _markBrokerPath(t);
      return;
    }
    await TailscalePlatform.primeLocalNetwork();
    await ControllerRegistry.instance.ensureLoaded();
    final trusted = (await AppSetupStore.loadTrustedHost())?.trim() ?? '';
    final profileLan =
        ControllerRegistry.instance.activeProfile?.lanHost?.trim() ?? '';
    if (Cs1PotBle.isSplitHost(trusted) ||
        Cs1PotBle.isSplitHost(profileLan) ||
        LanHost.isSplitRadioId(trusted) ||
        LanHost.isSplitRadioId(profileLan) ||
        LanHost.isSplitRadioId(_host)) {
      applyTwoCpuDiscovery(splitMcu: true);
    }
    if (_mqttLive && bound.isNotEmpty && bound != t) {
      await _grillMqtt?.close();
    }
    if (_disposed) return;

    if (TailnetHost.isTailnetIpv4(t)) {
      await AppSetupStore.saveTailnetHost(t);
      _host = t;
      _writeHost = t;
      _manualIp = '';
      await AppSetupStore.clearManualLanIp();
      state.value = state.value.copyWith(
        connected: false,
        wifiIp: t,
        tailnetLinked: true,
        linkLabel: 'VPN $t',
      );
      final ok = await _openTailnetMqtt();
      if (_disposed || !ok || !_mqttLive) {
        throw Exception(
          'Controller at $t needs Tailscale on the phone (iOS Tailscale app on LTE, '
          'or in-app Phone VPN under Remote access), then retry.',
        );
      }
      state.value = state.value.copyWith(
        connected: true,
        linkLabel: 'VPN $t',
      );
      startBackgroundReconnect();
      return;
    }

    _host = t;
    _writeHost = t;
    final typed =
        ControllerRegistry.instance.activeProfile?.manualLanIp?.trim() ?? '';
    _manualIp = typed == t ? t : '';
    if (_splitUnit ||
        Cs1PotBle.isSplitHost(trusted) ||
        Cs1PotBle.isSplitHost(profileLan) ||
        LanHost.isSplitRadioId(trusted) ||
        LanHost.isSplitRadioId(profileLan)) {
      applyTwoCpuDiscovery(splitMcu: true);
    }
    state.value = state.value.copyWith(
      connected: false,
      wifiIp: t,
      linkLabel: 'Connecting to $t',
    );
    try {
      if (_splitUnit) {
        await _openGrillMqtt();
      } else {
        await _ensureGrillMqtt(required: true);
      }
    } catch (e) {
      throw Exception('Controller MQTT is not connected to $t: $e');
    }
    if (_disposed || !_mqttLive) {
      throw Exception('Controller MQTT is not connected to $t');
    }
    await _rememberBrokerIp(t);
    _markBrokerPath(t);
    state.value = state.value.copyWith(
      connected: true,
      wifiIp: t,
      linkLabel: 'Wi-Fi',
    );
    _scheduleNetworkRefresh(force: true);
    startBackgroundReconnect();
    return;
  }

  Future<void> clearManualIpv4() async {
    _manualIp = '';
    await AppSetupStore.clearManualLanIp();
    final id = _activeControllerDeviceId.trim();
    if (id.isNotEmpty) {
      await ControllerRegistry.instance.setManualLanIp(id, null);
    }
  }

  /// Drop the typed address, look up this controller's hostname, and connect.
  Future<void> rediscoverControllerAddress() async {
    await ControllerRegistry.instance.ensureLoaded();
    var id = _activeControllerDeviceId.trim();
    if (id.isEmpty) {
      id = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    }
    if (id.isEmpty) {
      throw Exception('No controller is selected.');
    }
    _activeControllerDeviceId = LanHost.normalizeDeviceId(id) ?? id;
    _tempsLooksSyncedFor = '';
    await clearManualIpv4();
    await AppSetupStore.clearVerifiedLanIpForDevice(id);
    await AppSetupStore.clearLastLanIpForDevice(id);
    final profile = ControllerRegistry.instance.activeProfile;
    final hostRaw = (profile?.lanHost?.trim().isNotEmpty ?? false)
        ? profile!.lanHost!.trim()
        : id;
    final host = LanHost.isIpv4(hostRaw)
        ? ''
        : (LanHost.normalizeDisplay(hostRaw) ??
            LanHost.withLocalSuffix(hostRaw));
    if (host.isEmpty || LanHost.isIpv4(host)) {
      throw Exception('This controller has no hostname to look up.');
    }
    await TailscalePlatform.primeLocalNetwork();
    final ip = await TailscalePlatform.resolveLanIpv4(host);
    if (ip == null || !LanHost.isIpv4(ip) || TailnetHost.isTailnetIpv4(ip)) {
      throw Exception('Could not find the controller by name.');
    }
    await ControllerRegistry.instance.noteDiscoveredLanIp(
      _activeControllerDeviceId,
      ip,
    );
    await connectManualIpv4(ip);
  }

  /// One home-LAN IPv4 for MQTT when possible (avoids dialing every saved alias).
  Future<String?> _canonicalLanBrokerIpv4() async {
    if (_grillMqttOnHomeBroker) {
      return _grillMqtt!.boundHost.trim();
    }
    final verified =
        (await AppSetupStore.loadVerifiedLanIpForActiveDevice())?.trim() ?? '';
    if (LanHost.isIpv4(verified) && !TailnetHost.isTailnetIpv4(verified)) {
      return verified;
    }
    if (LanHost.isIpv4(_manualIp) && !TailnetHost.isTailnetIpv4(_manualIp)) {
      return _manualIp.trim();
    }
    final last =
        (await AppSetupStore.loadLastLanIpForActiveDevice())?.trim() ?? '';
    if (LanHost.isIpv4(last) && !TailnetHost.isTailnetIpv4(last)) {
      return last;
    }
    final id = _activeControllerDeviceId.trim();
    if (id.isNotEmpty) {
      final relink =
          await ControllerRegistry.instance.resolveLanIpv4ForRelink(id);
      if (relink != null &&
          LanHost.isIpv4(relink) &&
          !TailnetHost.isTailnetIpv4(relink)) {
        return relink.trim();
      }
    }
    if (_ble.isConnected) {
      final bleIp = (await _ble.readBrokerIpv4())?.trim() ?? '';
      if (LanHost.isIpv4(bleIp) && !TailnetHost.isTailnetIpv4(bleIp)) {
        return bleIp;
      }
    }
    if (LanHost.isIpv4(_writeHost) && !TailnetHost.isTailnetIpv4(_writeHost)) {
      return _writeHost.trim();
    }
    final wifiIp = state.value.wifiIp.trim();
    if (LanHost.isIpv4(wifiIp) && !TailnetHost.isTailnetIpv4(wifiIp)) {
      return wifiIp;
    }
    return null;
  }

  /// Addresses for the one MQTT socket. On home Wi-Fi use a single LAN IPv4.
  Future<List<String>> _brokerCandidates() async {
    final out = <String>[];
    void add(String? raw) {
      final t = raw?.trim() ?? '';
      if (t.isEmpty || out.contains(t)) return;
      out.add(t);
    }

    final onLan = await PhoneWifiInfo.hasLanWifiIpv4();
    if (!onLan) {
      if (TailnetHost.isTailnetIpv4(_manualIp)) {
        add(_manualIp);
        return out;
      }
      final tail = await _resolvedGrillTailnetIp();
      if (tail != null) add(tail);
      if (TailnetHost.isTailnetIpv4(_host)) add(_host);
      return out;
    }

    final canon = await _canonicalLanBrokerIpv4();
    if (canon != null) {
      return [canon];
    }

    final lookup = _host.trim().isEmpty ? state.value.lanHostname : _host;
    if (lookup.isNotEmpty && !TailnetHost.isTailnetIpv4(lookup)) {
      try {
        final addrs = await InternetAddress.lookup(lookup).timeout(
          const Duration(seconds: 2),
        );
        for (final a in addrs) {
          if (a.type == InternetAddressType.IPv4) add(a.address);
        }
      } catch (_) {}
    }
    final tail = await _resolvedGrillTailnetIp();
    if (tail != null) add(tail);
    return out;
  }

  Future<void>? _mqttOpen;

  bool _mqttConnectBackoffActive() {
    final until = _mqttConnectBackoffUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _noteMqttConnectFailure() {
    _mqttConnectFailStreak = (_mqttConnectFailStreak + 1).clamp(1, 8);
    const steps = [3, 5, 10, 15, 30, 45, 60, 90];
    final secs = steps[_mqttConnectFailStreak - 1];
    _mqttConnectBackoffUntil = DateTime.now().add(Duration(seconds: secs));
    LinkTrace.instance.mqtt('LAN MQTT backoff ${secs}s (streak $_mqttConnectFailStreak)');
  }

  void _noteMqttConnectSuccess() {
    _mqttConnectFailStreak = 0;
    _mqttConnectBackoffUntil = null;
    // Re-assert radio cloud enable after every LAN reconnect.
    if (commandPath.value.sendCookData) {
      unawaited(pushControllerCloudEnable(true));
    } else {
      unawaited(pushControllerCloudEnable(false));
    }
  }

  Future<void> _bindGrillMqttClientId() async {
    _grillMqtt ??= _newGrillMqtt();
    _grillMqtt!.bindClientId(await AppSetupStore.lanMqttClientId());
  }

  /// Opens the single controller MQTT socket if it is not already up.
  /// Status and commands share that socket. Background callers keep retrying
  /// when this attempt fails. A cook command waits and reports the failure.
  Future<void> _ensureGrillMqtt({bool required = false}) {
    if (_disposed || _splitUnit || _mqttLive) return Future<void>.value();
    if (!required && _mqttConnectBackoffActive()) return Future<void>.value();
    final inflight = _mqttOpen;
    Future<void> wait;
    if (inflight != null) {
      wait = inflight.then((_) async {
        if (_mqttLive || _disposed) return;
        if (required) await _openGrillMqtt();
      });
    } else {
      final job = _openGrillMqtt();
      _mqttOpen = job;
      wait = job.whenComplete(() {
        if (identical(_mqttOpen, job)) _mqttOpen = null;
      });
    }
    if (required) return wait;
    return wait.then<void>(
      (_) {},
      onError: (Object _) {
        if (!_mqttLive) _noteMqttConnectFailure();
      },
    );
  }

  Future<void> _connectGrillMqttOverVpn(String tail, int bridge) async {
    await _loadAndApplyMqttCreds();
    // Native closes the loopback socket within 30 s if the tailnet dial fails,
    // so a dead path errors fast; 45 s CONNACK covers a slow first DERP handshake.
    const ack = Duration(seconds: 45);
    final extras = await _probeLocalSubscribeExtras();
    try {
      await _grillMqtt!.connect(
        tail,
        tunnelPort: bridge,
        connackTimeout: ack,
        extraSubscribeTopics: extras,
      );
    } catch (e) {
      if (_disposed) rethrow;
      LinkTrace.instance.vpn('bridge diag: ${await TailscalePlatform.bridgeDiag(tail)}');
      // One retry: each local connection gets a fresh tailnet dial.
      LinkTrace.instance.vpn('MQTT over in-app VPN failed ($e), retrying once');
      await Future<void>.delayed(const Duration(seconds: 1));
      try {
        await _grillMqtt!.connect(
          tail,
          tunnelPort: bridge,
          connackTimeout: ack,
          extraSubscribeTopics: extras,
        );
      } catch (_) {
        LinkTrace.instance.vpn('bridge diag: ${await TailscalePlatform.bridgeDiag(tail)}');
        rethrow;
      }
    }
    LinkTrace.instance.vpn('bridge diag: ${await TailscalePlatform.bridgeDiag(tail)}');
  }

  Future<List<({String user, String pass})>> _mqttLoginCandidates() async {
    final out = <({String user, String pass})>[];
    void add(String user, String pass) {
      final u = user.trim();
      if (u.isEmpty || pass.isEmpty) return;
      if (out.any((c) => c.user == u && c.pass == pass)) return;
      out.add((user: u, pass: pass));
    }
    if (GrillMqttConfig.useDefaultLanLogin) {
      add(GrillMqtt.lanUsername, GrillMqtt.lanPassword);
    }
    final grillId = _grillMqttStorageId();
    if (grillId != null && grillId.isNotEmpty) {
      final stored = await AppSetupStore.loadLocalMqttCreds(grillId);
      if (stored != null) add(stored.user, stored.pass);
    } else {
      final any = await AppSetupStore.loadAnyLocalMqttCreds();
      if (any != null) add(any.user, any.pass);
    }
    return out;
  }

  Future<void> _loadAndApplyMqttCreds({int loginIndex = 0}) async {
    _grillMqtt ??= _newGrillMqtt();
    final logins = await _mqttLoginCandidates();
    if (logins.isEmpty) {
      _grillMqtt!.applyDefaultLanLogin();
    } else {
      final idx = loginIndex.clamp(0, logins.length - 1);
      final pick = logins[idx];
      _grillMqtt!.setCredentials(pick.user, pick.pass);
    }
    _mqttNeedsBleRepair = false;
    _mqttAuthBackoffUntil = null;
  }

  bool _mqttAuthBackoffActive() {
    final until = _mqttAuthBackoffUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  void _onMqttAuthRejected(Object e) {
    final text = '$e';
    if (!text.contains('login rejected')) return;
    _mqttNeedsBleRepair = true;
    _mqttAuthBackoffUntil = DateTime.now().add(const Duration(minutes: 2));
    if (!_disposed) {
      state.value = state.value.copyWith(
        connected: false,
        linkLabel: 'MQTT login rejected',
      );
    }
  }

  static bool _isMqttAuthRejected(Object e) =>
      '$e'.contains('login rejected');

  Future<void> _openGrillMqtt() async {
    if (_vpnMove) {
      for (var i = 0; i < 40 && _vpnMove && !_disposed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (_mqttLive) return;
    }
    if (_mqttAuthBackoffActive()) {
      throw Exception(
        'MQTT login failed. Pair over Bluetooth on the setup screen to refresh grill login.',
      );
    }
    if (_mqttConnectBackoffActive()) {
      throw Exception('Controller MQTT waiting out reconnect backoff');
    }
    if (_grillMqttOnHomeBroker) {
      _markBrokerPath(_grillMqtt!.boundHost);
      return;
    }
    await _bindGrillMqttClientId();
    final candidates = await _brokerCandidates();
    if (candidates.isEmpty) {
      throw Exception('Controller IP address is unknown');
    }
    Object? lastErr;
    _grillMqtt ??= _newGrillMqtt();
    await _loadAndApplyMqttCreds();
    var logins = await _mqttLoginCandidates();
    if (_ble.isConnected && !_mqttNeedsBleRepair) {
      await syncLocalMqttFromBle(force: false);
      logins = await _mqttLoginCandidates();
    }
    if (logins.isEmpty) {
      if (!_grillMqtt!.hasCredentials) {
        throw Exception(
          'LAN MQTT login is missing. Pair Bluetooth on the setup screen once to sync login.',
        );
      }
      logins = [(user: GrillMqtt.lanUsername, pass: GrillMqtt.lanPassword)];
    }
    for (final broker in candidates) {
      if (_disposed) return;
      if (TailnetHost.isTailnetIpv4(broker)) {
        for (var li = 0; li < logins.length; li++) {
          _grillMqtt!.setCredentials(logins[li].user, logins[li].pass);
          try {
            await AppSetupStore.saveTailnetHost(broker);
            final ok = await _openTailnetMqtt();
            if (ok && _mqttLive) {
              _markBrokerPath(broker);
              _noteMqttConnectSuccess();
              unawaited(_syncGrillTempUnitsFromPhone());
              unawaited(_syncSmokerDisplayNameFromPhone());
              schedulePortalVersionCheckIfReady();
              return;
            }
          } catch (e) {
            if (_isMqttAuthRejected(e) && li + 1 < logins.length) {
              LinkTrace.instance.mqtt(
                'tailnet login rejected (${logins[li].user}); trying next',
              );
              continue;
            }
            lastErr = e;
            if (_isMqttAuthRejected(e)) _mqttNeedsBleRepair = true;
          }
        }
        continue;
      }
      final extras = await _probeLocalSubscribeExtras();
      for (var li = 0; li < logins.length; li++) {
        if (_disposed) return;
        _grillMqtt!.setCredentials(logins[li].user, logins[li].pass);
        try {
          await _grillMqtt!.connect(broker, extraSubscribeTopics: extras);
          if (_disposed || !_mqttLive) continue;
          if (LanHost.isIpv4(broker) && !TailnetHost.isTailnetIpv4(broker)) {
            await _rememberBrokerIp(broker);
          }
          _markBrokerPath(broker);
          _mqttNeedsBleRepair = false;
          _mqttAuthBackoffUntil = null;
          _noteMqttConnectSuccess();
          unawaited(_syncGrillTempUnitsFromPhone());
          unawaited(_syncSmokerDisplayNameFromPhone());
          schedulePortalVersionCheckIfReady();
          return;
        } catch (e) {
          if (_isMqttAuthRejected(e) && li + 1 < logins.length) {
            LinkTrace.instance.mqtt(
              'LAN login rejected (${logins[li].user}); trying next',
            );
            continue;
          }
          lastErr = e;
          if (_isMqttAuthRejected(e)) _mqttNeedsBleRepair = true;
          break;
        }
      }
    }
    if (!_mqttLive &&
        lastErr != null &&
        !_isMqttAuthRejected(lastErr) &&
        await PhoneWifiInfo.hasLanWifiIpv4()) {
      final triedLan = candidates.any(
        (c) => LanHost.isIpv4(c) && !TailnetHost.isTailnetIpv4(c),
      );
      if (triedLan) {
        final fresh = await _mdnsLanIpv4Once();
        if (fresh != null && !candidates.contains(fresh) && !_disposed) {
          LinkTrace.instance.mqtt(
            'stored LAN failed; mDNS resolved $fresh',
          );
          await _rememberBrokerIp(fresh);
          final extras = await _probeLocalSubscribeExtras();
          try {
            await _grillMqtt!.connect(fresh, extraSubscribeTopics: extras);
            if (!_disposed && _mqttLive) {
              _markBrokerPath(fresh);
              _mqttNeedsBleRepair = false;
              _mqttAuthBackoffUntil = null;
              _noteMqttConnectSuccess();
              unawaited(_syncGrillTempUnitsFromPhone());
              unawaited(_syncSmokerDisplayNameFromPhone());
              schedulePortalVersionCheckIfReady();
              return;
            }
          } catch (e) {
            lastErr = e;
          }
        }
      }
    }
    if (!_mqttLive) _noteMqttConnectFailure();
    if (lastErr != null && _isMqttAuthRejected(lastErr)) {
      _mqttAuthBackoffUntil =
          DateTime.now().add(const Duration(seconds: 20));
      if (!_disposed) {
        state.value = state.value.copyWith(
          connected: false,
          linkLabel: 'MQTT login rejected',
        );
      }
    }
    throw lastErr ?? Exception('Controller MQTT is not connected');
  }

  static bool _isPlausibleLiveTempF(num v) =>
      !v.isNaN && v.isFinite && v >= 0 && v < 1200;

  /// Cook temperature in F. Below 0 is no reading (MQTT sends -1). 0 is no
  /// reading too: Bluetooth sends 0 when the probe has no value.
  static double? _cookTempF(num? v) {
    if (v == null || !_isPlausibleLiveTempF(v) || v <= 0) return null;
    return v.toDouble();
  }

  double? _liveChamberF(Map<String, dynamic> j) {
    for (final key in const ['chamber_f', 'pit_f', 'temp_f']) {
      final v = j[key];
      if (v is num) {
        final t = _cookTempF(v);
        if (t != null) return t;
      }
    }
    return null;
  }

  double? _liveFirepotF(Map<String, dynamic> j) {
    final v = j['firepot_f'];
    if (v is num) return _cookTempF(v);
    return null;
  }

  String? _firmwareFromLiveJson(Map<String, dynamic> j) {
    for (final key in const ['core_fw', 'fw', 'firmware_version']) {
      final v = j[key];
      if (v is! String) continue;
      final t = v.trim();
      if (t.isEmpty || t == 'unknown') continue;
      return t;
    }
    return null;
  }

  String? _commsFwFromLiveJson(Map<String, dynamic> j) {
    final v = j['comms_fw'];
    if (v is! String) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  String? _hwRevisionFromLiveJson(Map<String, dynamic> j) {
    final v = j['hw_revision'];
    if (v is! String) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  String? _smokerDisplayNameFromLiveJson(Map<String, dynamic> j) {
    if (!j.containsKey('smoker_display_name')) return null;
    final v = j['smoker_display_name'];
    if (v is! String) return null;
    return v.trim();
  }

  void _noteLiveControllerIdentity(Map<String, dynamic> j) {
    final liveName = _smokerDisplayNameFromLiveJson(j)?.trim() ?? '';
    if (liveName.isEmpty || LanHost.isHardwareIdLabel(liveName)) return;
    _adoptControllerDisplayName(
      liveName,
      fromDeviceId: j['device_id']?.toString(),
    );
  }

  int? _fwProgressFromLiveJson(Map<String, dynamic> j) {
    if (!j.containsKey('fw_progress')) return null;
    final v = j['fw_progress'];
    if (v is! num) return null;
    final p = v.round();
    if (p < -1) return -1;
    if (p > 100) return 100;
    return p;
  }

  String? _fwUpdateNoteFromLiveJson(Map<String, dynamic> j) {
    if (!j.containsKey('fw_update_note')) return null;
    final v = j['fw_update_note'];
    if (v is! String) return null;
    return v.trim();
  }

  DeviceState _applyRtdLiveFields(DeviceState cur, Map<String, dynamic> j) {
    if (j.containsKey('firepot_err')) {
      final raw = j['firepot_err'];
      final err = raw == true || raw == 1 || raw == 'true' || raw == '1';
      cur = cur.copyWith(firepotSensorError: err);
    }
    final hasStatus = j.containsKey('rtd_status');
    final hasLast = j.containsKey('rtd_last');
    if (!hasStatus && !hasLast) return cur;
    final status = j['rtd_status'];
    final last = j['rtd_last'];
    return cur.copyWith(
      rtdStatus: status is String ? status.trim() : cur.rtdStatus,
      rtdLastFault: last is String ? last.trim() : cur.rtdLastFault,
    );
  }

  DeviceState _applyLiveFirmwareFields(DeviceState cur, Map<String, dynamic> j) {
    final hasProgress = j.containsKey('fw_progress');
    final hasNote = j.containsKey('fw_update_note');
    final core = _firmwareFromLiveJson(j);
    final comms = _commsFwFromLiveJson(j);
    final target = j['fw_target'];
    final hasInstallComms = j.containsKey('fw_install_comms');
    final hasInstallCore = j.containsKey('fw_install_core');
    final hasCatComms = j.containsKey('fw_cat_comms');
    final hasCatCore = j.containsKey('fw_cat_core');
    final hasCatChannel = j.containsKey('fw_cat_channel');
    final hasCatOk = j.containsKey('fw_cat_ok');
    final hasCatSeq = j.containsKey('fw_cat_seq');
    final installComms = hasInstallComms && j['fw_install_comms'] is String
        ? (j['fw_install_comms'] as String).trim()
        : null;
    final installCore = hasInstallCore && j['fw_install_core'] is String
        ? (j['fw_install_core'] as String).trim()
        : null;
    if (!hasProgress &&
        !hasNote &&
        core == null &&
        comms == null &&
        target is! String &&
        !hasInstallComms &&
        !hasInstallCore &&
        !hasCatComms &&
        !hasCatCore &&
        !hasCatChannel &&
        !hasCatOk &&
        !hasCatSeq) {
      return _applyRtdLiveFields(cur, j);
    }
    final progress = (hasProgress && !(j['kind'] == 'meta' && !hasNote))
        ? _fwProgressFromLiveJson(j) ?? cur.fwProgress
        : cur.fwProgress;
    var catSeq = cur.fwCatSeq;
    if (hasCatSeq && j['fw_cat_seq'] is num) {
      catSeq = (j['fw_cat_seq'] as num).round();
    }
    var catOk = cur.fwCatOk;
    if (hasCatOk) {
      final raw = j['fw_cat_ok'];
      catOk = raw == true || raw == 1 || raw == 'true' || raw == '1';
    }
    String? catComms;
    if (hasCatComms && j['fw_cat_comms'] is String) {
      catComms = (j['fw_cat_comms'] as String).trim();
    }
    String? catCore;
    if (hasCatCore && j['fw_cat_core'] is String) {
      catCore = (j['fw_cat_core'] as String).trim();
    }
    String? catChannel;
    if (hasCatChannel && j['fw_cat_channel'] is String) {
      catChannel = (j['fw_cat_channel'] as String).trim();
    }
    final next = cur.copyWith(
      firmwareVersion: core ?? cur.firmwareVersion,
      commsFw: comms ?? cur.commsFw,
      fwTarget: target is String ? target.trim() : cur.fwTarget,
      fwProgress: progress,
      fwUpdateNote: hasNote ? (_fwUpdateNoteFromLiveJson(j) ?? '') : cur.fwUpdateNote,
      fwInstallComms: hasInstallComms ? (installComms ?? '') : (progress < 0 ? '' : cur.fwInstallComms),
      fwInstallCore: hasInstallCore ? (installCore ?? '') : (progress < 0 ? '' : cur.fwInstallCore),
      fwCatComms: hasCatComms ? (catComms ?? '') : cur.fwCatComms,
      fwCatCore: hasCatCore ? (catCore ?? '') : cur.fwCatCore,
      fwCatChannel: hasCatChannel ? (catChannel ?? '') : cur.fwCatChannel,
      fwCatOk: hasCatOk ? catOk : cur.fwCatOk,
      fwCatSeq: hasCatSeq ? catSeq : cur.fwCatSeq,
    );
    _clearFirmwareAlertIfCurrent(next);
    return _applyRtdLiveFields(next, j);
  }

  /// The ready banner is only for a version the controller does not have yet.
  void _clearFirmwareAlertIfCurrent(DeviceState s) {
    final alert = grillFirmwareAlert.value;
    if (alert == null) return;
    final installed = s.firmwareVersion.trim();
    if (installed.isEmpty) return;
    if (!grillIsBehind(installed: installed, published: alert.version)) {
      grillFirmwareAlert.value = null;
    }
  }

  void _syncGrillFirmwareSessionFromLive(Map<String, dynamic> j) {
    if (!j.containsKey('fw_update_active')) return;
    final raw = j['fw_update_active'];
    final active =
        raw == true || raw == 1 || raw == 'true' || raw == '1';
    if (active) {
      _firmwareUiHoldUntil = null;
      final was = firmwareUpdateActive.value;
      firmwareUpdateActive.value = true;
      if (!was && !firmwareScreenOpen.value) {
        grillFirmwareUpdateUiSignal.value++;
      }
    } else {
      final hold = _firmwareUiHoldUntil;
      if (hold != null && DateTime.now().isBefore(hold)) return;
      _firmwareUiHoldUntil = null;
      firmwareUpdateActive.value = false;
    }
  }

  /// Cloud probe payloads carry the controller they were published for.
  /// A retained Bench 1 Meater message must not paint onto Jeff's Traeger.
  bool _probeCloudOwnedByActive(Map<String, dynamic> j) {
    final raw = j['probes_cloud'];
    final map = raw is Map
        ? raw
        : (j['kind'] == 'probes_cloud' ? j : null);
    if (map is! Map) return true;
    final owner = map['device_id']?.toString().trim() ?? '';
    if (owner.isEmpty) return true;
    final active = _activeControllerDeviceId.trim();
    if (active.isEmpty) return true;
    return LanHost.deviceIdsMatch(owner, active);
  }

  ProbesCloudMqtt? _probesCloudFromLive(Map<String, dynamic> j) {
    final has = j.containsKey('probes_cloud') || j['kind'] == 'probes_cloud';
    if (!has) return null;
    if (!_probeCloudOwnedByActive(j)) {
      return const ProbesCloudMqtt();
    }
    if (j.containsKey('probes_cloud')) {
      return ProbesCloudMqtt.fromJson(j['probes_cloud']) ??
          const ProbesCloudMqtt();
    }
    return ProbesCloudMqtt.fromJson(j) ?? const ProbesCloudMqtt();
  }

  DeviceState _applyProbeMqttFold(DeviceState cur, Map<String, dynamic> j) {
    var next = cur;
    final cloud = _probesCloudFromLive(j);
    if (cloud != null) {
      next = next.copyWith(probesCloud: cloud);
    }
    if (j.containsKey('probes_local')) {
      next = next.copyWith(
        probesLocal: ProbesLocalMqtt.fromJson(j['probes_local']) ??
            const ProbesLocalMqtt(),
      );
    } else if (j['kind'] == 'probes_local') {
      next = next.copyWith(
        probesLocal: ProbesLocalMqtt.fromJson(j) ?? const ProbesLocalMqtt(),
      );
    }
    final meat = liveMeatProbesFromLiveJson(j);
    if (j.containsKey('meat_probes')) {
      next = next.copyWith(probesLocal: ProbesLocalMqtt(probes: meat));
    } else if (meat.isNotEmpty) {
      next = next.copyWith(probesLocal: ProbesLocalMqtt(probes: meat));
    }
    return next;
  }

  void _notifyChildproofEnabledIfNeeded(bool wasEnabled, bool nowEnabled) {
    if (!wasEnabled && nowEnabled) {
      updateNotice.value = _childproofEnabledNotice;
    }
  }

  DeviceState _keepChildproofHold(DeviceState next) {
    var out = next;
    if (_holdChildproofOn != null) {
      out = out.copyWith(childproofLockEnabled: _holdChildproofOn);
    }
    if (_holdChildproofIdle != null) {
      out = out.copyWith(childproofIdleMin: _holdChildproofIdle);
    }
    return out;
  }

  List<bool>? _meatProbeOnFromLive(Map<String, dynamic> j) {
    final v = j['meat_probe_en'];
    if (v is! List || v.length < 4) return null;
    return [
      for (var i = 0; i < 4; i++) v[i] == true || v[i] == 1,
    ];
  }

  List<double>? _meatProbeCalFromLive(Map<String, dynamic> j) {
    final v = j['meat_probe_cal_f'];
    if (v is! List || v.length < 4) return null;
    return [
      for (var i = 0; i < 4; i++)
        v[i] is num ? (v[i] as num).toDouble() : 0.0,
    ];
  }

  bool? _liveBoolField(Map<String, dynamic> j, String key) {
    final v = j[key];
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final t = v.trim().toLowerCase();
      if (t == 'true' || t == '1') return true;
      if (t == 'false' || t == '0') return false;
    }
    return null;
  }

  String? _liveCookModeField(Map<String, dynamic> j) {
    final mode = j['cook_mode'];
    if (mode is String && mode.isNotEmpty) return mode;
    return null;
  }

  void _completeProvisionLiveProbe(Map<String, dynamic> j) {
    final c = _provisionLiveProbe;
    if (c == null || c.isCompleted) return;
    c.complete(j);
  }

  Future<void> _maybeSignalGrillReprovisionFromLive(Map<String, dynamic> j) async {
    if (_disposed || _grillReprovisionSignaled) return;
    if (!await AppSetupStore.isSetupDone()) return;
    final status = j['status'] is String
        ? j['status'] as String
        : state.value.statusMsg;
    if (j['wifi_sta_up'] == true &&
        !GrillBleTrust.requiresPhoneReprovision(status)) {
      return;
    }
    if (!GrillBleTrust.liveRequiresPhoneBleSetup(j, statusMsg: status)) {
      return;
    }
    _grillReprovisionSignaled = true;
    onGrillRequiresBleSetup?.call();
  }

  /// After LAN MQTT connect: true when the grill needs Bluetooth setup again.
  Future<bool> probeBleReprovisionFromLive({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (!_mqttLive) return true;

    bool needsSetup(Map<String, dynamic> j) {
      final status = j['status'] is String
          ? j['status'] as String
          : state.value.statusMsg;
      if (j['wifi_sta_up'] == true &&
          !GrillBleTrust.requiresPhoneReprovision(status)) {
        return false;
      }
      return GrillBleTrust.liveRequiresPhoneBleSetup(j, statusMsg: status);
    }

    final cached = _grillMqtt?.live;
    if (cached != null) {
      final j = Map<String, dynamic>.from(cached);
      if (GrillBleTrust.liveExplicitlyBlePaired(j)) return false;
      if (needsSetup(j)) return true;
    }

    _provisionLiveProbe = Completer<Map<String, dynamic>>();
    try {
      final j = await _provisionLiveProbe!.future.timeout(timeout);
      if (GrillBleTrust.liveExplicitlyBlePaired(j)) return false;
      return needsSetup(j);
    } on TimeoutException {
      final cached = _grillMqtt?.live;
      if (cached != null) {
        final j = Map<String, dynamic>.from(cached);
        if (j['wifi_sta_up'] == true && j['ble_pairing_ready'] != true) {
          return false;
        }
        if (j['kind'] == 'live') {
          return false;
        }
      }
      if (_mqttLive) return false;
      // Fail closed only when the grill may be factory-reset (no confirmed STA).
      return true;
    } finally {
      _provisionLiveProbe = null;
    }
  }

  bool get mqttNeedsBleRepair => _mqttNeedsBleRepair;

  bool get mqttAuthBackoffActive => _mqttAuthBackoffActive();

  bool _homeBrokerMatchesActiveProfile() {
    if (!_splitUnit || !_mqttLive || !_grillMqttOnHomeBroker) {
      return false;
    }
    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (bound.isEmpty) return false;
    if (!LanHost.isIpv4(bound)) {
      return _brokerMatchesTarget(bound, _activeControllerDeviceId) ||
          _brokerMatchesTarget(bound, _host.trim());
    }
    final profile = ControllerRegistry.instance.activeProfile;
    for (final raw in [
      profile?.discoveredLanIp,
      profile?.manualLanIp,
      state.value.wifiIp,
      _manualIp,
      _writeHost,
    ]) {
      final ip = raw?.trim() ?? '';
      if (ip == bound) return true;
    }
    return _brokerMatchesTarget(bound, _activeControllerDeviceId) ||
        _brokerMatchesTarget(bound, _host.trim());
  }

  bool _reconcileActiveControllerFromLive(String liveId) {
    final active = _activeControllerDeviceId.trim();
    final live = liveId.trim();
    if (active.isEmpty) return live.isEmpty;
    if (live.isEmpty) {
      return _homeBrokerMatchesActiveProfile();
    }
    return ControllerCommandGate.matches(active, live);
  }

  static const _wrongUnitBackoff = Duration(seconds: 45);

  void _handleWrongUnitLive(String liveId) {
    if (_disposed) return;
    final active = _activeControllerDeviceId.trim();
    final live = liveId.trim();
    if (active.isEmpty || live.isEmpty) return;
    if (ControllerCommandGate.matches(active, live)) return;
    LinkTrace.instance.path('wrong unit mqtt live=$live want=$active');
    _grillSnapshotTrusted = false;
    _verifiedLiveDeviceId = '';
    _wrongUnitMqttUntil = DateTime.now().add(_wrongUnitBackoff);
    final liveShort = LanHost.stripLocalSuffix(live);
    final wantShort = LanHost.stripLocalSuffix(active);
    state.value = state.value.copyWith(
      linkLabel: 'Wrong controller on LAN ($liveShort, selected $wantShort)',
      grillDataLive: false,
    );
    unawaited(_closeGrillMqttSession());
    unawaited(AppSetupStore.clearVerifiedLanIpForDevice(active));
    _publishLinkPaths();
  }

  void _onGrillLive(Map<String, dynamic> j) {
    if (_disposed) return;
    final liveId = j['device_id']?.toString().trim() ?? '';
    if (j['factory_reset'] == true) {
      if (!_reconcileActiveControllerFromLive(liveId) || _panelFactoryResetSeen) {
        return;
      }
      _panelFactoryResetSeen = true;
      LinkTrace.instance.path('panel factory reset');
      onGrillFactoryResetFromPanel?.call();
      return;
    }
    if (!_reconcileActiveControllerFromLive(liveId)) {
      _handleWrongUnitLive(liveId);
      return;
    }
    _takeCookAlertFromLive(j);
    _syncGrillFirmwareSessionFromLive(j);
    _verifiedLiveDeviceId =
        LanHost.normalizeDeviceId(liveId) ?? liveId.trim();
    _wrongUnitMqttUntil = null;
    if (liveId.isNotEmpty &&
        _activeControllerDeviceId.isNotEmpty &&
        LanHost.deviceIdsMatch(liveId, _activeControllerDeviceId)) {
      final lanIp = _resolvedHomeBrokerIpv4();
      if (lanIp.isNotEmpty) {
        unawaited(
          AppSetupStore.saveVerifiedLanIp(_activeControllerDeviceId, lanIp),
        );
        unawaited(
          ControllerRegistry.instance.noteDiscoveredLanIp(
            _activeControllerDeviceId,
            lanIp,
          ),
        );
        ControllerRegistry.instance.markLanReachableOnline(
          _activeControllerDeviceId,
          online: true,
        );
        unawaited(
          ControllerRegistry.instance.confirmPhoneProvisioned(
            _activeControllerDeviceId,
          ),
        );
      }
    }
    if (j['wifi_sta_up'] is bool) {
      state.value = _applyWifiLiveFields(state.value, j);
    }
    // Prefer `cloud`; S3 status historically only had `cloud_mqtt_link_ok`.
    final cloudLive =
        _liveBoolField(j, 'cloud') ?? _liveBoolField(j, 'cloud_mqtt_link_ok');
    if (cloudLive != null) {
      state.value = state.value.copyWith(cloudConnected: cloudLive);
    }
    _maybeResyncControllerCloudEnable(j);
    _adoptBleLocalFromLive(j);
    _maybeRepairControllerCloudLogin(j);
    unawaited(_syncTempsLooks());
    if (_splitUnit && _mqttLive) {
      _publishLinkPaths();
    }
    final splitLan = _splitUnit && _mqttLive;
    if (!_grillSnapshotTrusted && !_liveJsonHasValidCookTelemetry(j)) {
      if (!splitLan) return;
      if (_liveChamberF(j) == null && _liveFirepotF(j) == null) return;
    }
    _grillSnapshotTrusted = true;
    _lastLiveAt = DateTime.now();
    _maybeCompleteSplitFromStatus(j);
    _completeProvisionLiveProbe(j);
    unawaited(_maybeSignalGrillReprovisionFromLive(j));
    // LAN MQTT may be live while [DeviceState.activePath] still says vpn/empty
    // from an older session; recompute before any path gate.
    _publishLinkPaths();
    final cur = state.value;
    final fwLive = _firmwareFromLiveJson(j);
    final onHomeMqtt = _grillMqttOnHomeBroker;
    final bleOwnsCook = !_splitUnit &&
        !onHomeMqtt &&
        cur.activePath == 'ble' &&
        _ble.isConnected;
    if (bleOwnsCook) {
      final chamber = _liveChamberF(j);
      final firepot = _liveFirepotF(j);
      double? numOf(String key) {
        final v = j[key];
        return v is num ? v.toDouble() : null;
      }
      state.value = _applyLiveFirmwareFields(
        _applyWifiLiveFields(
        _applyProbeMqttFold(
        cur.copyWith(
        applyChamberF: true,
        applyFirepotF: true,
        chamberF: chamber,
        firepotF: firepot,
        brightnessPct: numOf('brightness_pct') ?? cur.brightnessPct,
        backlightSleepMin:
            numOf('backlight_sleep_min')?.round() ?? cur.backlightSleepMin,
        tzId: j['tz_id'] is String ? j['tz_id'] as String : cur.tzId,
        relightF: numOf('relight_f') ?? cur.relightF,
        chamberCalOffsetF:
            numOf('chamber_cal_offset_f') ?? cur.chamberCalOffsetF,
        firepotTc: _liveBoolField(j, 'firepot_tc') ?? cur.firepotTc,
        resumePowerLoss:
            _liveBoolField(j, 'resume_power_loss') ?? cur.resumePowerLoss,
        resumeMaxS: numOf('resume_max_s')?.round() ?? cur.resumeMaxS,
        cookDiag: _liveBoolField(j, 'cook_diag') ?? cur.cookDiag,
        recipeWaiting: _recipeWaitingFromLive(j) ?? cur.recipeWaiting,
        recipeWaitingName: _recipeNameFromLive(j) ?? cur.recipeWaitingName,
        recipeId: _recipeStr(j, 'id') ?? cur.recipeId,
        recipeLoadErr: j['recipe_load_err'] is String
            ? j['recipe_load_err'] as String
            : '',
        recipeLoadErrId: j['recipe_load_err_id'] is String
            ? j['recipe_load_err_id'] as String
            : '',
        recipeStatus: _recipeStr(j, 'status') ?? cur.recipeStatus,
        recipeStep: _recipeInt(j, 'step_index') ?? cur.recipeStep,
        recipeStepCount: _recipeInt(j, 'step_count') ?? cur.recipeStepCount,
        recipeRunId: _recipeInt(j, 'run_id') ?? cur.recipeRunId,
        recipeRemainingS: _recipeInt(j, 'remaining_s') ?? cur.recipeRemainingS,
        recipeWaitTemp: _recipeBool(j, 'wait_temp') ?? cur.recipeWaitTemp,
        recipeSuspended: _recipeBool(j, 'suspended') ??
            (_recipeStr(j, 'status') == null ? cur.recipeSuspended : false),
        recipeChoice: _recipeStr(j, 'choice') ?? cur.recipeChoice,
        recipeChoiceN: _recipeInt(j, 'choice_n') ?? cur.recipeChoiceN,
        recipeSkipMask: _recipeInt(j, 'skip_mask') ?? cur.recipeSkipMask,
        meatProbeOn: _meatProbeOnFromLive(j) ?? cur.meatProbeOn,
        meatProbeCalF: _meatProbeCalFromLive(j) ?? cur.meatProbeCalF,
        meatProbeProfile: meatProbeProfileFromLive(j) ?? cur.meatProbeProfile,
        meatProbeCurves: meatProbeCurvesFromLive(j) ?? cur.meatProbeCurves,
        meatCalNames: meatCalLiveFrom(j)?.names ?? cur.meatCalNames,
        meatCalUsed: meatCalLiveFrom(j)?.used ?? cur.meatCalUsed,
        pelletWarnPct: numOf('pellet_warn_pct') ?? cur.pelletWarnPct,
        pelletCalEmptyMm: numOf('pellet_empty_mm') ?? cur.pelletCalEmptyMm,
        pelletCalFullMm: numOf('pellet_full_mm') ?? cur.pelletCalFullMm,
        pelletTofEnabled: j['pellet_tof_enabled'] is bool
            ? j['pellet_tof_enabled'] as bool
            : cur.pelletTofEnabled,
        pelletSensorInstalled: pelletSensorFlag(j) ?? cur.pelletSensorInstalled,
        applyPelletReading: j.containsKey('pellet_level_pct') ||
            j.containsKey('pellet_distance_mm'),
        pelletPct: () {
          if (!j.containsKey('pellet_level_pct')) return cur.pelletPct;
          final v = numOf('pellet_level_pct');
          return v != null && v >= 0 ? v : null;
        }(),
        pelletDistanceMm: () {
          if (!j.containsKey('pellet_distance_mm')) return cur.pelletDistanceMm;
          final v = numOf('pellet_distance_mm');
          return v != null && v >= 0 && v < 8190 ? v : null;
        }(),
        fanOn: j['fan_on'] is bool ? j['fan_on'] as bool : cur.fanOn,
        unitsFahrenheit: _phoneDisplayUnitsF(
          grillUnitsFahrenheit:
              j['units_f'] is bool ? j['units_f'] as bool : null,
        ),
        themeDark: j['theme_dark'] is bool ? j['theme_dark'] as bool : cur.themeDark,
        childproofLockEnabled: j['childproof_enabled'] is bool
            ? j['childproof_enabled'] as bool
            : cur.childproofLockEnabled,
        childproofIdleMin: () {
          final v = j['childproof_idle_min'];
          if (v is num) return v.round().clamp(1, 30);
          return cur.childproofIdleMin;
        }(),
        grillBlePaired: _liveBoolField(j, 'ble_paired') ?? cur.grillBlePaired,
        firmwareVersion: fwLive ?? cur.firmwareVersion,
        hwRevision: _hwRevisionFromLiveJson(j) ?? cur.hwRevision,
        smokerDisplayName:
            _smokerDisplayNameFromLiveJson(j) ?? cur.smokerDisplayName,
        settingsApiAvailable: true,
      ),
        j,
      ),
        j,
      ),
      j,
      );
      state.value = _keepSetpointReadback(
        _applyRecipeLive(_paintCookHold(state.value, cur, j), j),
        j,
      );
      state.value = _keepChildproofHold(state.value);
      _noteLiveControllerIdentity(j);
      _notifyChildproofEnabledIfNeeded(
        cur.childproofLockEnabled,
        state.value.childproofLockEnabled,
      );
      _maybePushFahrenheitToGrill(
        j['units_f'] is bool ? j['units_f'] as bool : null,
      );
      _applyGrillBleTrustFromStatus(state.value.statusMsg, liveJson: j);
      _publishLinkPaths();
      return;
    }
    final chamber = _liveChamberF(j);
    final firepot = _liveFirepotF(j);
    double? numOf(String key) {
      final v = j[key];
      return v is num ? v.toDouble() : null;
    }

    final broker = _grillMqtt?.boundHost.trim() ?? '';
    final vpn = TailnetHost.isTailnetIpv4(broker);
    state.value = _paintCookHold(
      _applyLiveFirmwareFields(
      _applyWifiLiveFields(
      _applyProbeMqttFold(
      cur.copyWith(
      connected: true,
      mqttBrokerHost: broker.isNotEmpty ? broker : cur.mqttBrokerHost,
      tailnetLinked: broker.isNotEmpty ? vpn : cur.tailnetLinked,
      linkLabel: broker.isNotEmpty
          ? (vpn ? 'VPN' : 'Wi-Fi')
          : (_mqttLive ? 'Wi-Fi' : cur.linkLabel),
      go: _liveBoolField(j, 'go') ?? cur.go,
      cookMode: _liveCookModeField(j) ?? cur.cookMode,
      pLevel: _pLevelFromLiveJson(j, cur.pLevel),
      setpointF: () {
        final v = j['setpoint_f'];
        if (v is num) return v.toDouble();
        final p = double.tryParse('$v');
        return p ?? cur.setpointF;
      }(),
      applyChamberF: true,
      applyFirepotF: true,
      chamberF: chamber,
      firepotF: firepot,
      statusMsg: () {
        final raw = j['status'] ?? j['status_msg'];
        return raw is String
            ? _grillStatusForPhone(raw, cur.statusMsg, live: j)
            : cur.statusMsg;
      }(),
      augerOn: j['auger_on'] is bool ? j['auger_on'] as bool : cur.augerOn,
      hotrodOn: j['hotrod_on'] is bool ? j['hotrod_on'] as bool : cur.hotrodOn,
      fanOn: j['fan_on'] is bool ? j['fan_on'] as bool : cur.fanOn,
      primeActive: j['prime_active'] is bool ? j['prime_active'] as bool : cur.primeActive,
      doorMode: j.containsKey('door_mode') ? j['door_mode'] == true : cur.doorMode,
      doorLeftS: j['door_left_s'] is num ? (j['door_left_s'] as num).round() : cur.doorLeftS,
      cookRunS: j['cook_run_s'] is num ? (j['cook_run_s'] as num).round() : cur.cookRunS,
      totalRunS: j['total_run_s'] is num ? (j['total_run_s'] as num).round() : cur.totalRunS,
      manualAugerHold:
          j['manual_auger'] is bool ? j['manual_auger'] as bool : cur.manualAugerHold,
      manualHotrodHold:
          j['manual_hotrod'] is bool ? j['manual_hotrod'] as bool : cur.manualHotrodHold,
      brightnessPct: numOf('brightness_pct') ?? cur.brightnessPct,
      backlightSleepMin:
          numOf('backlight_sleep_min')?.round() ?? cur.backlightSleepMin,
      tzId: j['tz_id'] is String ? j['tz_id'] as String : cur.tzId,
      relightF: numOf('relight_f') ?? cur.relightF,
      chamberCalOffsetF:
          numOf('chamber_cal_offset_f') ?? cur.chamberCalOffsetF,
      firepotTc: _liveBoolField(j, 'firepot_tc') ?? cur.firepotTc,
      resumePowerLoss:
          _liveBoolField(j, 'resume_power_loss') ?? cur.resumePowerLoss,
      resumeMaxS: numOf('resume_max_s')?.round() ?? cur.resumeMaxS,
      cookDiag: _liveBoolField(j, 'cook_diag') ?? cur.cookDiag,
      recipeWaiting: _recipeWaitingFromLive(j) ?? cur.recipeWaiting,
      recipeWaitingName:
          _recipeNameFromLive(j) ?? cur.recipeWaitingName,
      recipeId: _recipeStr(j, 'id') ?? cur.recipeId,
      recipeStatus: _recipeStr(j, 'status') ?? cur.recipeStatus,
      recipeStep: _recipeInt(j, 'step_index') ?? cur.recipeStep,
      recipeStepCount: _recipeInt(j, 'step_count') ?? cur.recipeStepCount,
      recipeRunId: _recipeInt(j, 'run_id') ?? cur.recipeRunId,
      recipeRemainingS: _recipeInt(j, 'remaining_s') ?? cur.recipeRemainingS,
      recipeWaitTemp: _recipeBool(j, 'wait_temp') ?? cur.recipeWaitTemp,
      recipeSuspended: _recipeBool(j, 'suspended') ??
          (_recipeStr(j, 'status') == null ? cur.recipeSuspended : false),
      recipeChoice: _recipeStr(j, 'choice') ?? cur.recipeChoice,
      recipeChoiceN: _recipeInt(j, 'choice_n') ?? cur.recipeChoiceN,
      recipeSkipMask: _recipeInt(j, 'skip_mask') ?? cur.recipeSkipMask,
      meatProbeOn: _meatProbeOnFromLive(j) ?? cur.meatProbeOn,
      meatProbeCalF: _meatProbeCalFromLive(j) ?? cur.meatProbeCalF,
      meatProbeProfile: meatProbeProfileFromLive(j) ?? cur.meatProbeProfile,
      meatProbeCurves: meatProbeCurvesFromLive(j) ?? cur.meatProbeCurves,
      meatCalNames: meatCalLiveFrom(j)?.names ?? cur.meatCalNames,
      meatCalUsed: meatCalLiveFrom(j)?.used ?? cur.meatCalUsed,
      pelletWarnPct: numOf('pellet_warn_pct') ?? cur.pelletWarnPct,
      pelletCalEmptyMm: numOf('pellet_empty_mm') ?? cur.pelletCalEmptyMm,
      pelletCalFullMm: numOf('pellet_full_mm') ?? cur.pelletCalFullMm,
      pelletTofEnabled: j['pellet_tof_enabled'] is bool
          ? j['pellet_tof_enabled'] as bool
          : cur.pelletTofEnabled,
      pelletSensorInstalled: pelletSensorFlag(j) ?? cur.pelletSensorInstalled,
      applyPelletReading: j.containsKey('pellet_level_pct') ||
          j.containsKey('pellet_distance_mm'),
      pelletPct: () {
        if (!j.containsKey('pellet_level_pct')) return cur.pelletPct;
        final v = numOf('pellet_level_pct');
        return v != null && v >= 0 ? v : null;
      }(),
      pelletDistanceMm: () {
        if (!j.containsKey('pellet_distance_mm')) return cur.pelletDistanceMm;
        final v = numOf('pellet_distance_mm');
        return v != null && v >= 0 && v < 8190 ? v : null;
      }(),
      unitsFahrenheit: _phoneDisplayUnitsF(
        grillUnitsFahrenheit:
            j['units_f'] is bool ? j['units_f'] as bool : null,
      ),
      themeDark: j['theme_dark'] is bool ? j['theme_dark'] as bool : cur.themeDark,
      childproofLockEnabled: j['childproof_enabled'] is bool
          ? j['childproof_enabled'] as bool
          : cur.childproofLockEnabled,
      childproofIdleMin: () {
        final v = j['childproof_idle_min'];
        if (v is num) return v.round().clamp(1, 30);
        return cur.childproofIdleMin;
      }(),
      grillBlePaired: _liveBoolField(j, 'ble_paired') ?? cur.grillBlePaired,
      firmwareVersion: fwLive ?? cur.firmwareVersion,
      hwRevision: _hwRevisionFromLiveJson(j) ?? cur.hwRevision,
      smokerDisplayName:
          _smokerDisplayNameFromLiveJson(j) ?? cur.smokerDisplayName,
      settingsApiAvailable: true,
    ),
      j,
    ),
      j,
    ),
    j,
    ),
      cur,
      j,
    );
    state.value = _keepSetpointReadback(state.value, j);
    state.value = _applyRecipeLive(state.value, j);
    state.value = _keepChildproofHold(state.value);
    _noteLiveControllerIdentity(j);
    _notifyChildproofEnabledIfNeeded(
      cur.childproofLockEnabled,
      state.value.childproofLockEnabled,
    );
    _maybePushFahrenheitToGrill(
      j['units_f'] is bool ? j['units_f'] as bool : null,
    );
    final tail = j['tailnet_ip'];
    if (tail is String && TailnetHost.isTailnetIpv4(tail)) {
      unawaited(AppSetupStore.saveTailnetHost(tail));
    }
    _applyGrillBleTrustFromStatus(state.value.statusMsg, liveJson: j);
    final failUntil = _splitFailUntil;
    if (failUntil != null && DateTime.now().isBefore(failUntil)) {
      state.value = state.value.copyWith(statusMsg: _splitFailMsg);
    } else {
      _splitFailUntil = null;
    }
    if (_mqttLive && _grillMqttOnHomeBroker) {
      final curLink = state.value.linkLabel.trim();
      if (curLink == wifiReconnectingLabel ||
          curLink == wifiConnectingLabel ||
          curLink.startsWith('Reconnecting')) {
        state.value = state.value.copyWith(
          connected: true,
          linkLabel: 'Wi-Fi',
        );
      }
    }
    _publishLinkPaths();
  }

  /// null until cst/live carries this command's result.
  bool? _cmdAckResult(Map<String, dynamic>? snap, int cmdId) {
    final ack = snap?['cmd_ack'];
    if (ack is! Map) return null;
    final id = ack['id'];
    final got = id is num ? id.toInt() : int.tryParse('$id');
    if (got != cmdId) return null;
    final ok = ack['ok'];
    if (ok == true || ok == 1 || ok == 'true' || ok == '1') return true;
    if (ok == false || ok == 0 || ok == 'false' || ok == '0') return false;
    return null;
  }

  /// Settings go to the broker on the controller. Ack is the next `cst/live` snapshot.
  Future<void> _cookViaMqtt(Map<String, dynamic> fields, String timeoutMessage) async {
    _requireCommandTarget();
    final link = _grillMqtt;
    if (link == null || !link.isConnected) {
      throw Exception('Controller MQTT is not connected');
    }
    final viaVpn = TailnetHost.isTailnetIpv4(link.boundHost);
    final ackWait = _mqttAckWaitForFields(viaVpn: viaVpn);
    LinkTrace.instance.cmdOut(
      viaVpn ? 'VPN' : 'WiFi',
      CookCmdSummary.fromMqttFields(fields),
    );
    final ackWant = _cookAckWant(fields);
    final cmdId = await _nextSplitCmdId();
    final wire = Map<String, dynamic>.from(fields)..['cmd_id'] = cmdId;
    try {
      await link.resubscribeLive();
    } catch (_) {}
    await link.publishCmd(wire);
    LinkTrace.instance.mqtt(
      'cmd ack wait ${ackWait.inSeconds}s ${viaVpn ? '(VPN)' : ''} $wire',
    );
    final deadline = DateTime.now().add(ackWait);
    while (DateTime.now().isBefore(deadline)) {
      if (fields['firepot_tc'] == true && _firepotEnableRefused(link.live)) {
        throw Exception('Firepot sensor fault');
      }
      final ack = _cmdAckResult(link.live, cmdId);
      if (ack == false) {
        throw Exception("Controller didn't confirm (rejected)");
      }
      if (ack == true ||
          link.matches(ackWant) ||
          _standbyBleConfirms(ackWant)) {
        LinkTrace.instance.mqtt('cmd ack ok $fields');
        return;
      }
      await Future<void>.delayed(SmokerAck.pollInterval);
    }
    LinkTrace.instance.mqtt('cmd ack timeout: $timeoutMessage');
    throw Exception(timeoutMessage);
  }

  /// The `recipe` block rides the controller status. `waiting` means a recipe
  /// from the Online portal is loaded and will not run until Start.
  bool? _recipeWaitingFromLive(Map<String, dynamic> j) {
    final r = j['recipe'];
    if (r is Map) return r['status']?.toString() == 'waiting';
    if (j.containsKey('meat_probe_en') && j.containsKey('resume_max_s')) {
      return false;
    }
    return null;
  }

  String? _recipeNameFromLive(Map<String, dynamic> j) {
    final r = j['recipe'];
    if (r is! Map) return null;
    final name = r['name']?.toString().trim() ?? '';
    return name.isNotEmpty ? name : (r['id']?.toString() ?? '');
  }

  /// Null when this frame says nothing about recipes. Empty when it says
  /// none is loaded.
  String? _recipeStr(Map<String, dynamic> j, String key) {
    final r = j['recipe'];
    if (r is Map) {
      final raw = r[key]?.toString() ?? '';
      if (key == 'status' && raw == 'completed') return 'done';
      return raw;
    }
    if (j.containsKey('meat_probe_en') && j.containsKey('resume_max_s')) {
      return '';
    }
    return null;
  }

  bool? _recipeBool(Map<String, dynamic> j, String key) {
    final r = j['recipe'];
    if (r is! Map || !r.containsKey(key)) return null;
    return r[key] == true;
  }

  int? _recipeInt(Map<String, dynamic> j, String key) {
    final r = j['recipe'];
    if (r is! Map) return null;
    final v = r[key];
    return v is num ? v.round() : null;
  }

  List<String>? _liveStringList(Map<String, dynamic> j, String key, int count) {
    final raw = j[key];
    if (raw is! List || raw.length < count) return null;
    return [for (var i = 0; i < count; i++) raw[i]?.toString() ?? ''];
  }

  void _noteTempsLook(Map<String, dynamic> j) {
    final names = _liveStringList(j, 'probe_names', 4);
    final colors = _liveStringList(j, 'temps_colors', 7);
    if (names == null || colors == null) return;
    final bars = _liveStringList(j, 'temps_bars', 4) ?? const ['', '', '', ''];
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
    if (j.containsKey('temps_alert_f')) tempsAlertFromController = true;
    tempsLookFromController = true;
    tempsLookTick.value = tempsLookTick.value + 1;
  }

  DeviceState _applyRecipeLive(DeviceState cur, Map<String, dynamic> j) {
    _noteTempsLook(j);
    final next = cur.copyWith(
      recipeWaiting: _recipeWaitingFromLive(j) ?? cur.recipeWaiting,
      recipeWaitingName: _recipeNameFromLive(j) ?? cur.recipeWaitingName,
      recipeId: _recipeStr(j, 'id') ?? cur.recipeId,
      recipeLoadErr: j['recipe_load_err'] is String
          ? j['recipe_load_err'] as String
          : cur.recipeLoadErr,
      recipeLoadErrId: j['recipe_load_err_id'] is String
          ? j['recipe_load_err_id'] as String
          : cur.recipeLoadErrId,
      recipeStatus: _recipeStr(j, 'status') ?? cur.recipeStatus,
      recipeStep: _recipeInt(j, 'step_index') ?? cur.recipeStep,
      recipeStepCount: _recipeInt(j, 'step_count') ?? cur.recipeStepCount,
      recipeRunId: _recipeInt(j, 'run_id') ?? cur.recipeRunId,
      recipeRemainingS: _recipeInt(j, 'remaining_s') ?? cur.recipeRemainingS,
      recipeWaitTemp: _recipeBool(j, 'wait_temp') ?? cur.recipeWaitTemp,
      recipeSuspended: _recipeBool(j, 'suspended') ??
          (_recipeStr(j, 'status') == null ? cur.recipeSuspended : false),
      recipeChoice: _recipeStr(j, 'choice') ?? cur.recipeChoice,
      recipeChoiceN: _recipeInt(j, 'choice_n') ?? cur.recipeChoiceN,
      recipeSkipMask: _recipeInt(j, 'skip_mask') ?? cur.recipeSkipMask,
    );
    return next;
  }

  Future<void> loadRecipe(String recipeId) async {
    if (!_lanCookLive || _phoneWifiDown) {
      throw Exception('Load needs the phone and controller on Wi-Fi');
    }
    state.value = state.value.copyWith(recipeLoadErr: '', recipeLoadErrId: '');
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_load': recipeId},
        'Controller did not confirm the recipe load',
      );
    });
  }

  /// Start the recipe loaded on the controller, including one that already finished.
  Future<void> startWaitingRecipe() async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_start': true},
        'Controller did not confirm the recipe start',
      );
    });
  }

  Future<void> cancelWaitingRecipe() async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_cancel': true},
        'Controller did not confirm the recipe cancel',
      );
    });
  }

  /// Hold the step clock. The cook stays in Heat or Smoke.
  Future<void> suspendRecipe() async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_suspend': true},
        'Controller did not confirm suspend',
      );
    });
  }

  Future<void> resumeRecipe() async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_resume': true},
        'Controller did not confirm resume',
      );
    });
  }

  /// Leave the running step. The controller starts the next one and reports it.
  Future<void> skipRecipe() async {
    final next = state.value.recipeStep + 1;
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_skip': true, 'recipe_ack_step': next},
        'Controller did not confirm the skip',
      );
    });
  }

  /// Leave a step that is waiting for the user. The next step starts.
  Future<void> ackRecipe() async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_ack': true},
        'Controller did not confirm continue',
      );
    });
  }

  /// Stay on the running step.
  Future<void> continueRecipe() async {
    final prev = state.value.recipeChoiceN;
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_continue': true, 'recipe_ack_choice_n': prev},
        'Controller did not confirm continue',
      );
    });
  }

  /// Gray a later step. The controller skips it when the cook reaches it.
  Future<void> markRecipeSkip(int step) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_skip_at': step},
        'Controller did not confirm the skip',
      );
    });
  }

  /// Keep a later step that was marked to be skipped.
  Future<void> clearRecipeSkip(int step) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'recipe_skip_clear': step},
        'Controller did not confirm continue',
      );
    });
  }

  /// OFF: stop the controller; UI follows controller ack only.
  Future<void> powerOff() async {
    _preemptSplitCookQueue();
    _cookCmdGen++;
    final cancelPrime = state.value.primeActive;
    await _withSmokerCommand(() async {
      if (cancelPrime) {
        await _cookPrimary(
          const {'prime_active': false},
          'Controller did not confirm prime cancel',
        );
      }
      await _cookPrimary(
        const {'go': false, 'cook_mode': 'Off'},
        'Controller did not confirm OFF',
      );
    });
  }

  Future<void> setGo(bool on) async {
    if (!on) {
      await powerOff();
      return;
    }
    await _withSmokerCommand(() async {
      await _cookPrimary(
        const {'go': true},
        'Controller did not confirm ON',
      );
    });
  }

  /// Heat or Smoke while the other is already on: stay on and change mode.
  /// `go: true` is in the same frame so a later off key cannot win.
  /// Bluetooth must not also send UI 50; that verb toggles Go.
  Future<void> engageCookMode(String mode) async {
    if (mode != 'Heat' && mode != 'Smoke') return;
    final gen = _cookCmdGen;
    await _withSmokerCommand(() async {
      if (gen != _cookCmdGen) return;
      await _cookPrimary(
        {'cook_mode': mode, 'go': true},
        'Controller did not confirm $mode',
      );
    });
  }

  Future<void> setCookMode(String mode) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'cook_mode': mode},
        'Controller did not confirm cook mode',
      );
    });
  }

  Future<void> setPLevel(String level) async {
    if (!Cs1PotEntities.pLevels.contains(level)) return;
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'p_level': level},
        'Controller did not confirm smoke level',
      );
    });
  }

  Future<void> _withSmokerCommand(Future<void> Function() run) async {
    _setWaitingSmokerAck(true);
    try {
      await run();
    } catch (e) {
      rethrow;
    } finally {
      _setWaitingSmokerAck(false);
    }
  }

  Future<void> stepPLevel(int direction) async {
    final options = Cs1PotEntities.pLevels;
    final idx = options.indexOf(state.value.pLevel);
    final cur = idx < 0 ? 0 : idx;
    final next = (cur + direction) % options.length;
    final wrapped = next < 0 ? next + options.length : next;
    await setPLevel(options[wrapped]);
  }

  /// Settings -> Units. Fahrenheit unless this call passes false (explicit Celsius).
  Future<void> applyUnitsDisplayPreference(bool fahrenheit) async {
    await setUnitsFahrenheit(fahrenheit);
  }

  /// Settings -> Home Assistant. Saves on phone and sends to controller (MQTT or BLE).
  Future<void> applyHomeAssistantBaseUrlToGrill(
    String raw, {
    int? lanWsPort,
  }) async {
    final trimmed = raw.trim();
    final normalized = trimmed.isEmpty
        ? ''
        : AppSetupStore.normalizeHomeAssistantBaseUrl(trimmed);
    if (normalized.isEmpty) {
      await AppSetupStore.clearHomeAssistantBaseUrl();
    } else {
      await AppSetupStore.saveHomeAssistantBaseUrl(normalized);
    }
    await _refreshHaStatusPolicy();
    final cmd = <String, dynamic>{'ha_base_url': normalized};
    await _withSmokerCommand(() async {
      _requireCommandTarget();
      await _ensureGrillMqtt(required: false);
      if (_grillMqtt?.isConnected == true) {
        await _grillMqtt!.publishCmd(cmd);
        return;
      }
      if (_ble.isConnected) {
        await _ble.sendCfg('HA_BASE', normalized);
        return;
      }
      throw Exception(
        'Connect to the controller on Wi-Fi or Bluetooth to send Home Assistant settings.',
      );
    });
  }

  Future<void> setUnitsFahrenheit(bool fahrenheit) async {
    _userChoseCelsius = !fahrenheit;
    await AppSetupStore.saveUserChoseCelsius(_userChoseCelsius);
    state.value = state.value.copyWith(unitsFahrenheit: fahrenheit);
    await _withSmokerCommand(() async {
      final fields = <String, dynamic>{'units_f': fahrenheit};
      if (!fahrenheit) {
        fields['display_units_c'] = true;
      }
      await _cookPrimary(
        fields,
        'Controller did not confirm units',
      );
    });
    state.value = state.value.copyWith(unitsFahrenheit: fahrenheit);
  }

  Future<void> setBrightnessPct(double value) async {
    final v = value.clamp(10, 100).toDouble();
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'brightness_pct': v},
        'Controller did not confirm brightness',
      );
    });
  }

  Future<void> adjustBrightness(int direction) async {
    await setBrightnessPct(state.value.brightnessPct + direction * 10);
  }

  Future<void> setBacklightSleepMin(int minutes) async {
    final v = minutes.clamp(5, 240).toInt();
    state.value = state.value.copyWith(backlightSleepMin: v);
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'backlight_sleep_min': v},
        'Controller did not confirm backlight sleep',
      );
    });
  }

  Future<void> adjustBacklightSleep(int direction) async {
    await setBacklightSleepMin(state.value.backlightSleepMin + direction * 5);
  }

  Future<void> setTimeZone(String id) async {
    state.value = state.value.copyWith(tzId: id);
    final now = DateTime.now();
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {
          'time_unix': now.toUtc().millisecondsSinceEpoch ~/ 1000,
          'tz_off_min': now.timeZoneOffset.inMinutes,
          'tz_id': id,
        },
        'Controller did not confirm time zone',
      );
    });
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
    final previousOn = List<bool>.from(state.value.meatProbeOn);
    final previousCal = List<double>.from(state.value.meatProbeCalF);
    final previousProfile = List<int>.from(state.value.meatProbeProfile);
    _applyOptimisticCookFields(cmd);
    try {
      await _cookPrimary(
        cmd,
        'Controller did not confirm the meat probe',
      );
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(
          meatProbeOn: previousOn,
          meatProbeCalF: previousCal,
          meatProbeProfile: previousProfile,
        );
      }
      rethrow;
    }
  }

  Future<void> setMeatProbeCurve({
    required int slot,
    required String name,
    required double a,
    required double b,
    required double c,
  }) async {
    final cmd = <String, dynamic>{
      'meat_probe_curve': slot.clamp(0, 3),
      'name': name,
      'a': a,
      'b': b,
      'c': c,
    };
    final previous = List<MeatProbeCurve>.from(state.value.meatProbeCurves);
    final previousProfile = List<int>.from(state.value.meatProbeProfile);
    _applyOptimisticCookFields(cmd);
    try {
      await _cookPrimary(
        cmd,
        'Controller did not confirm the probe curve',
      );
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(
          meatProbeCurves: previous,
          meatProbeProfile: previousProfile,
        );
      }
      rethrow;
    }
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
    await _cookPrimary(cmd, 'Controller did not confirm the calibration');
  }

  Future<void> setMeatCalName({required int slot, required String name}) async {
    final cmd = <String, dynamic>{
      'meat_cal_name': name,
      'slot': slot.clamp(0, 1),
    };
    final previous = List<String>.from(state.value.meatCalNames);
    _applyOptimisticCookFields(cmd);
    try {
      await _cookPrimary(
        cmd,
        'Controller did not confirm the probe name',
      );
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(meatCalNames: previous);
      }
      rethrow;
    }
  }

  bool _firepotEnableRefused(Map<String, dynamic>? live) {
    if (live == null) return false;
    if (_liveBoolField(live, 'firepot_tc') == true) return false;
    return live['status']?.toString().trim() == 'Firepot sensor fault';
  }

  Future<void> setFirepotTc(bool on) async {
    if (on &&
        !GrillLiveStatus.firepotHasActualReading(state.value.firepotF)) {
      return;
    }
    final previous = state.value.firepotTc;
    try {
      await _withSmokerCommand(() async {
        await _cookPrimary(
          {'firepot_tc': on},
          'Controller did not confirm the firepot sensor',
        );
      });
    } catch (e) {
      if (!_disposed) {
        state.value = state.value.copyWith(firepotTc: previous);
      }
      if ('$e'.contains('Firepot sensor fault')) return;
      rethrow;
    }
  }

  Future<void> setCookDiag(bool on) async {
    final previous = state.value.cookDiag;
    state.value = state.value.copyWith(cookDiag: on);
    try {
      await _withSmokerCommand(() async {
        await _cookPrimary(
          {'cook_diag': on},
          'Controller did not confirm Cook Diagnostics',
        );
      });
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(cookDiag: previous);
      }
      rethrow;
    }
  }

  Future<void> setResumePowerLoss(bool on) async {
    final previous = state.value.resumePowerLoss;
    state.value = state.value.copyWith(resumePowerLoss: on);
    try {
      await _withSmokerCommand(() async {
        await _cookPrimary(
          {'resume_power_loss': on},
          'Controller did not confirm resume after power loss',
        );
      });
    } catch (_) {
      if (!_disposed) {
        state.value = state.value.copyWith(resumePowerLoss: previous);
      }
      rethrow;
    }
  }

  /// 30 to 1800 s in 30 s steps, the same range the panel uses.
  Future<void> setResumeMaxS(int seconds) async {
    final v = ((seconds / 30).round() * 30).clamp(30, 1800);
    final previous = state.value.resumeMaxS;
    state.value = state.value.copyWith(resumeMaxS: v);
    try {
      await _withSmokerCommand(() async {
        await _cookPrimary(
          {'resume_max_s': v},
          'Controller did not confirm the power loss limit',
        );
      });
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

  /// True while a cook is on. A factory reset is refused then.
  bool get cookOnForReset => state.value.go;

  Future<void> setRelightF(double value) async {
    var v = (value / 10).roundToDouble() * 10;
    v = v.clamp(122, 750).toDouble();
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'relight_f': v},
        'Controller did not confirm relight',
      );
    });
  }

  Future<void> adjustRelightF(int direction) async {
    await setRelightF(state.value.relightF + direction * 10);
  }

  Future<void> setChamberCalOffsetF(double value) async {
    var v = value.roundToDouble();
    v = v.clamp(-30, 30).toDouble();
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'chamber_cal_offset_f': v},
        'Controller did not confirm chamber RTD cal',
      );
    });
  }

  Future<void> adjustChamberCalOffsetF(int direction) async {
    await setChamberCalOffsetF(state.value.chamberCalOffsetF + direction);
  }

  /// User-facing trim where 0 = no offset stored in NVS.
  Future<void> setChamberCalUserDeltaF(double userDelta) async {
    await setChamberCalOffsetF(
      ChamberRtdCal.factoryZeroF + userDelta.roundToDouble(),
    );
  }

  /// Shift offset so displayed chamber matches [targetF] (uses latest live read).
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
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'pellet_warn_pct': v},
        'Controller did not confirm pellet warn',
      );
    });
  }

  Future<void> adjustPelletWarn(int direction) async {
    await setPelletWarnPct(state.value.pelletWarnPct + direction * 5);
  }

  Future<void> setPelletCalEmptyMm(double value) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'pellet_empty_mm': value},
        'Controller did not confirm pellet cal',
      );
    });
  }

  Future<void> setPelletCalFullMm(double value) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'pellet_full_mm': value},
        'Controller did not confirm pellet cal',
      );
    });
  }

  Future<void> setPelletTofEnabled(bool enabled) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'pellet_tof_enabled': enabled},
        'Controller did not confirm pellet ToF',
      );
    });
  }

  /// Panel touch lock (NVS pin + session timer on the IPS display).
  /// The switch moves now. The command still waits for the controller.
  Future<void> setChildproofLock({
    required bool enabled,
    int? pin,
  }) {
    if (_holdChildproofOn == null) {
      _childproofOnConfirmed = state.value.childproofLockEnabled;
    }
    _holdChildproofOn = enabled;
    state.value = state.value.copyWith(childproofLockEnabled: enabled);
    final prev = _childproofOnChain ?? Future<void>.value();
    final run = prev.catchError((Object _) {}).then(
      (_) => _sendChildproofLock(enabled, pin),
    );
    _childproofOnChain = run;
    return run;
  }

  Future<void> _sendChildproofLock(bool enabled, int? pin) async {
    if (_holdChildproofOn != enabled) return;
    final was = _childproofOnConfirmed ?? !enabled;
    _childproofOnSends++;
    try {
      await _withSmokerCommand(() async {
        final fields = <String, dynamic>{'childproof_enabled': enabled};
        if (pin != null) {
          fields['childproof_pin'] = pin.clamp(0, 9999);
        }
        await _cookPrimary(
          fields,
          enabled
              ? 'Controller did not confirm childproof lock'
              : 'Controller did not confirm childproof off',
        );
      });
      if (_holdChildproofOn != enabled) return;
      _holdChildproofOn = null;
      _childproofOnConfirmed = null;
      if (!was && enabled) {
        _notifyChildproofEnabledIfNeeded(false, true);
      }
    } catch (e) {
      if (_holdChildproofOn != enabled) return;
      final back = _childproofOnConfirmed ?? !enabled;
      _holdChildproofOn = null;
      _childproofOnConfirmed = null;
      state.value = state.value.copyWith(childproofLockEnabled: back);
      Error.throwWithStackTrace(e, StackTrace.current);
    } finally {
      _childproofOnSends--;
    }
  }

  /// Move the switch before the code dialog. No command until [setChildproofLock].
  void stageChildproofLock(bool enabled) {
    if (_childproofOnSends > 0) return;
    if (_holdChildproofOn == null) {
      _childproofOnConfirmed = state.value.childproofLockEnabled;
    }
    _holdChildproofOn = enabled;
    state.value = state.value.copyWith(childproofLockEnabled: enabled);
  }

  void abandonChildproofLockStage() {
    if (_childproofOnSends > 0) return;
    final back = _childproofOnConfirmed;
    if (back == null) return;
    _holdChildproofOn = null;
    _childproofOnConfirmed = null;
    state.value = state.value.copyWith(childproofLockEnabled: back);
  }

  Future<void> setChildproofIdleMin(int minutes) {
    final v = minutes.clamp(1, 30);
    if (_holdChildproofIdle == null) {
      _childproofIdleConfirmed = state.value.childproofIdleMin;
    }
    _holdChildproofIdle = v;
    state.value = state.value.copyWith(childproofIdleMin: v);
    final prev = _childproofIdleChain ?? Future<void>.value();
    final run = prev.catchError((Object _) {}).then(
      (_) => _sendChildproofIdle(v),
    );
    _childproofIdleChain = run;
    return run;
  }

  Future<void> _sendChildproofIdle(int minutes) async {
    if (_holdChildproofIdle != minutes) return;
    try {
      await _withSmokerCommand(() async {
        await _cookPrimary(
          {'childproof_idle_min': minutes},
          'Controller did not confirm the lock timer',
        );
      });
      if (_holdChildproofIdle != minutes) return;
      _holdChildproofIdle = null;
      _childproofIdleConfirmed = null;
    } catch (e) {
      if (_holdChildproofIdle != minutes) return;
      final back = _childproofIdleConfirmed ?? minutes;
      _holdChildproofIdle = null;
      _childproofIdleConfirmed = null;
      state.value = state.value.copyWith(childproofIdleMin: back);
      Error.throwWithStackTrace(e, StackTrace.current);
    }
  }

  Future<void> adjustChildproofIdleMin(int direction) {
    final cur = _holdChildproofIdle ?? state.value.childproofIdleMin;
    return setChildproofIdleMin(cur + direction);
  }

  /// Fast VL53 polling while the phone pellet cal screen is open.
  Future<void> setPelletCalLive(bool enabled) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'pellet_cal_live': enabled},
        'Controller did not confirm pellet cal live',
      );
    });
  }

  Future<void> refreshPelletLiveReadings() async {
    if (_disposed || !state.value.connected) return;
    final pellet = await _getSensor(Cs1PotEntities.sensorPellet);
    final dist = await _getSensor(Cs1PotEntities.sensorPelletDistanceMm);
    if (_disposed) return;
    final cur = state.value;
    state.value = cur.copyWith(
      pelletPct: pellet ?? cur.pelletPct,
      pelletDistanceMm: dist ?? cur.pelletDistanceMm,
    );
  }

  /// ST7796 hardware reset + full UI redraw on the panel (2-CPU S3).
  Future<void> resetPanelScreen() async {
    await _withSmokerCommand(() async {
      _requireCommandTarget();
      await _ensureGrillMqtt(required: true);
      await _publishGrillCmd(const {'panel_reset': true});
      LinkTrace.instance.path('panel reset -> LAN MQTT');
    });
  }

  /// Erases controller NVS and reboots (cook must be off). Phone should clear setup after.
  /// Does not use the live command gate — factory reset must reach the radio module even
  /// when telemetry has not matched yet.
  Future<void> factoryReset() async {
    const payload = {'factory_reset': true};
    var sent = false;

    Future<void> tryWs() async {
      final link = _grillMqtt;
      if (link != null && link.isConnected) {
        await link.publishCmd(payload);
        sent = true;
        LinkTrace.instance.path('factory reset -> LAN MQTT');
      }
    }

    try {
      await tryWs();
    } catch (e) {
      LinkTrace.instance.path('factory reset WS/MQTT: $e');
    }

    if (_ble.isConnected) {
      try {
        await _ble.sendCommand('CFG FACTORY_RESET');
        sent = true;
        LinkTrace.instance.path('factory reset -> BLE CFG FACTORY_RESET');
      } catch (e) {
        LinkTrace.instance.path('factory reset BLE: $e');
      }
    }

    if (!sent) {
      throw StateError(
        'Could not reach the controller. Stay near it on Wi-Fi or Bluetooth and try again.',
      );
    }
    await Future<void>.delayed(const Duration(seconds: 3));
  }

  Future<bool> attemptGrillFactoryReset() async {
    try {
      await factoryReset();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearPhoneSetupForReprovision() async {
    _grillReprovisionSignaled = false;
    _grillTrustMismatchNotified = false;
    await disconnect(clearState: true);
    await ControllerRegistry.instance.ensureLoaded();
    final id = ControllerRegistry.instance.activeDeviceId;
    if (id != null && id.isNotEmpty) {
      await ControllerRegistry.instance.removeControllerFromPhone(id);
    }
    ControllerCatalog.invalidatePortalCache();
    await AppSetupStore.clearForReprovision();
  }

  Future<String?> startGrillFirmwareUpdate({String target = 'both'}) async {
    if (state.value.go) {
      return 'Turn the cook off before updating the controller.';
    }
    await checkCloudVersions(refreshPortal: true);
    if (_disposed) return 'Update canceled.';
    final which = target == 'comms' || target == 'core' || target == 'both'
        ? target
        : 'both';
    final note = which == 'comms'
        ? 'Updating Communications'
        : which == 'core'
            ? 'Updating Core'
            : 'Updating Communications first';
    try {
      _requireCommandTarget();
      await _ensureGrillMqtt(required: false);
      if (_grillMqtt?.isConnected == true) {
        await _grillMqtt!.publishCmd({'fw_update': true, 'fw_target': which});
        _firmwareUiHoldUntil = DateTime.now().add(const Duration(seconds: 25));
        firmwareUpdateActive.value = true;
        state.value = state.value.copyWith(
          fwTarget: which,
          fwUpdateNote: note,
        );
        return null;
      }
    } catch (e) {
      LinkTrace.instance.path('fw update mqtt: $e');
    }
    return 'Connect over home Wi-Fi to start the update.';
  }

  Future<String?> completeGrillFirmwareAlert({required bool startUpdate}) async {
    final ver = grillFirmwareAlert.value?.version ?? '';
    grillFirmwareAlert.value = null;
    if (!startUpdate) {
      if (ver.isNotEmpty) {
        final prefs = await AppSetupStore.loadNetworkPrefs();
        final deviceId = prefs['mqttId']?.trim() ?? '';
        if (deviceId.isNotEmpty) {
          await AppSetupStore.saveFwAlertSkippedVersion(deviceId, ver);
        }
      }
      return null;
    }
    grillFirmwareUpdateUiSignal.value++;
    final choice = _firmwareUpdateChoice();
    if (choice == null) return 'Firmware is current.';
    return startGrillFirmwareUpdate(target: choice);
  }

  /// Communications first when it is behind. Core only when Communications is current.
  String? _firmwareUpdateChoice() {
    final s = state.value;
    final c = updateCheck.value;
    if (grillIsBehind(installed: s.commsFw, published: c.commsVersion)) return 'both';
    if (grillIsBehind(installed: s.firmwareVersion, published: c.grillVersion)) return 'core';
    return null;
  }

  Future<void> _triggerGrillManifestCheck() async {
    try {
      await _ensureGrillMqtt(required: false);
      if (_grillMqtt?.isConnected != true) return;
      await _grillMqtt!.publishCmd({'fw_manifest_check': true});
    } catch (e) {
      LinkTrace.instance.path('fw manifest check cmd: $e');
    }
  }

  Future<void> _waitForGrillCatalogAfter(int priorSeq) async {
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(milliseconds: 350));
      if (_disposed) return;
      final s = state.value;
      if (s.fwCatSeq > priorSeq) return;
      if (priorSeq == 0 && s.fwCatOk && (s.fwCatComms.isNotEmpty || s.fwCatCore.isNotEmpty)) {
        return;
      }
    }
  }

  /// Split radio id the catalog uses to pick Development vs Stable.
  Future<String?> _firmwareCatalogDeviceId() async {
    final liveId = firmwareCatalogDeviceId(
      _grillMqtt?.live?['device_id']?.toString(),
    );
    if (liveId != null) return liveId;
    final fromState = firmwareCatalogDeviceId(state.value.lanHostname);
    if (fromState != null) return fromState;
    final portalId = firmwareCatalogDeviceId(await _activePortalDeviceId());
    if (portalId != null) return portalId;
    return firmwareCatalogDeviceId(_activeControllerDeviceId);
  }

  Map<String, dynamic>? _catalogFromGrill(DeviceState s, String hw) {
    if (!s.fwCatOk) return null;
    if (s.fwCatCore.isEmpty && s.fwCatComms.isEmpty) return null;
    return <String, dynamic>{
      if (s.fwCatCore.isNotEmpty)
        'core': <String, dynamic>{'version': s.fwCatCore},
      if (s.fwCatComms.isNotEmpty)
        'comms': <String, dynamic>{'version': s.fwCatComms},
      'hw_version': hw,
      if (s.fwCatChannel.trim().isNotEmpty) 'channel': s.fwCatChannel.trim(),
    };
  }

  Future<Map<String, dynamic>?> _fetchPortalFirmwareCatalog(
    PortalApi api,
    String hw, {
    required bool refreshPortal,
    String? deviceId,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final bust = refreshPortal || attempt > 0;
      final latest = await api.fetchFirmwareLatest(
        hw,
        cacheBust: bust,
        deviceId: deviceId,
      );
      if (latest != null) {
        _lastGoodPortalFirmware = latest;
        _lastGoodPortalFirmwareDeviceId = deviceId ?? '';
        return latest;
      }
      if (attempt == 0) {
        await Future.delayed(const Duration(milliseconds: 450));
      }
    }
    return null;
  }

  Future<void> checkCloudVersions({bool refreshPortal = false}) async {
    if (_cloudVersionCheckRunning || _disposed) return;
    _cloudVersionCheckRunning = true;
    try {
      if (!firmwareUpdateActive.value) {
        state.value = state.value.copyWith(
          fwInstallComms: '',
          fwInstallCore: '',
        );
      }
      const defaultHw = '0.0.1b';
      final priorCatSeq = state.value.fwCatSeq;
      final api = PortalApi();
      final hwRaw = state.value.hwRevision.trim();
      final portalHw = RegExp(r'^\d+\.\d+\.\d+(?:[a-z]|beta_\d+)?$').hasMatch(hwRaw);
      final hw = portalHw ? hwRaw : defaultHw;
      final deviceId = await _firmwareCatalogDeviceId();
      final manifestFuture = _triggerGrillManifestCheck();
      final appFuture = api.fetchAppLatest();
      final grillFuture = _fetchPortalFirmwareCatalog(
        api,
        hw,
        refreshPortal: refreshPortal,
        deviceId: deviceId,
      );
      await manifestFuture;
      await _waitForGrillCatalogAfter(priorCatSeq);
      final appLatest = await appFuture;
      var grillLatest = await grillFuture;
      if (grillLatest == null &&
          !refreshPortal &&
          _lastGoodPortalFirmware != null &&
          _lastGoodPortalFirmwareDeviceId == (deviceId ?? '')) {
        grillLatest = _lastGoodPortalFirmware;
      }
      final s = state.value;
      // The radio catalog is what Update installs. Prefer it when the check
      // just finished, so a Stable phone fetch cannot offer a Core image
      // this Development controller will refuse as current.
      final fromGrill = _catalogFromGrill(s, hw);
      if (fromGrill != null) {
        final portalCore = grillLatest?['core'];
        final portalComms = grillLatest?['comms'];
        final grillCore = fromGrill['core'];
        final grillComms = fromGrill['comms'];
        grillLatest = <String, dynamic>{
          ...?grillLatest,
          ...fromGrill,
          if (grillCore is Map)
            'core': <String, dynamic>{
              ...Map<String, dynamic>.from(grillCore),
              if (portalCore is Map &&
                  portalCore['version']?.toString() ==
                      grillCore['version']?.toString() &&
                  portalCore['alert_user'] == true)
                'alert_user': true,
            },
          if (grillComms is Map)
            'comms': <String, dynamic>{
              ...Map<String, dynamic>.from(grillComms),
              if (portalComms is Map &&
                  portalComms['version']?.toString() ==
                      grillComms['version']?.toString() &&
                  portalComms['alert_user'] == true)
                'alert_user': true,
            },
        };
        if (grillLatest['core'] is Map &&
            (grillLatest['core'] as Map)['alert_user'] == true) {
          grillLatest['alert_user'] = true;
        }
      }
      final installedGrill = s.firmwareVersion.trim();
      final installedComms = s.commsFw.trim();
      if (grillLatest == null && refreshPortal) {
        updateCheck.value = updateCheckFrom(
          installedApp: AppVersion.name,
          installedBuild: AppVersion.build,
          installedGrill: installedGrill,
          installedComms: installedComms,
          hwRevision: hw,
          appLatest: appLatest,
          grillLatest: null,
          platform: Platform.isAndroid ? 'android' : 'ios',
        );
        LinkTrace.instance.path('cloud version check: VPS firmware catalog unavailable');
      } else {
        final check = updateCheckFrom(
          installedApp: AppVersion.name,
          installedBuild: AppVersion.build,
          installedGrill: installedGrill,
          installedComms: installedComms,
          hwRevision: hw,
          appLatest: appLatest,
          grillLatest: grillLatest,
          platform: Platform.isAndroid ? 'android' : 'ios',
        );
        updateCheck.value = check;
      }
      final check = updateCheck.value;
      _lastCloudVersionCheckAt = DateTime.now();
      final behind = check.grillAlertUser &&
          check.grillUpdate &&
          check.grillVersion.isNotEmpty &&
          grillIsBehind(
            installed: state.value.firmwareVersion,
            published: check.grillVersion,
          );
      if (!behind ||
          firmwareUpdateActive.value ||
          firmwareStepActive(
            fwProgress: state.value.fwProgress,
            fwUpdateNote: state.value.fwUpdateNote,
          )) {
        if (!behind) grillFirmwareAlert.value = null;
      } else {
        final prefs = await AppSetupStore.loadNetworkPrefs();
        final deviceId = prefs['mqttId']?.trim() ?? '';
        final skipped = deviceId.isEmpty
            ? null
            : await AppSetupStore.loadFwAlertSkippedVersion(deviceId);
        if (skipped != check.grillVersion) {
          grillFirmwareAlert.value =
              GrillFirmwareAlert(version: check.grillVersion);
        } else {
          grillFirmwareAlert.value = null;
        }
      }
    } catch (e) {
      LinkTrace.instance.path('cloud version check: $e');
    } finally {
      _cloudVersionCheckRunning = false;
    }
  }

  void schedulePortalVersionCheckIfReady({bool force = false}) {
    if (_disposed) return;
    unawaited(() async {
      final email = (await AppSetupStore.loadPortalEmail())?.trim() ?? '';
      if (email.isEmpty) return;
      _portalEmailConfigured = true;
      final last = _lastCloudVersionCheckAt;
      if (!force &&
          last != null &&
          DateTime.now().difference(last) < const Duration(minutes: 60)) {
        return;
      }
      await checkCloudVersions();
    }());
  }

  Future<void> adjustSetpoint(double delta) async {
    final grilled = await _readGrillSetpointF();
    final cur = grilled ?? state.value.setpointF;
    double next;
    if (delta > 0) {
      if (cur >= 225) {
        next = ((cur / 25).floor() * 25) + 25;
      } else {
        next = ((cur / 5).round() * 5) + 5;
      }
    } else {
      if (cur > 225) {
        next = ((cur / 25).ceil() * 25) - 25;
        if (next < 225) next = 225;
      } else {
        next = ((cur / 5).round() * 5) - 5;
      }
    }
    next = next.clamp(140, 450);
    await _applySetpoint(next);
  }

  static const _tempsLookSlots = <String, String>{
    'chamber': 'chamber',
    'firepot': 'fire',
    'set': 'set',
    'local:meat1': 'p1',
    'local:meat2': 'p2',
    'local:meat3': 'p3',
    'local:meat4': 'p4',
  };

  /// Send each saved pill outline to the selected controller once the cook
  /// link is up. The controller stores them in NVS and paints them on the
  /// next frame. A failed send is tried again on the next status.
  Future<void> _syncTempsLooks() async {
    if (_disposed || _tempsLooksSyncing != null || !_lanCookLive) return;
    final id = _activeControllerDeviceId.trim();
    if (id.isEmpty || _tempsLooksSyncedFor == id) return;
    final run = _syncTempsLooksBody(id);
    _tempsLooksSyncing = run;
    try {
      await run;
    } finally {
      if (identical(_tempsLooksSyncing, run)) _tempsLooksSyncing = null;
    }
  }

  Future<void> _syncTempsLooksBody(String id) async {
    if (_disposed || _activeControllerDeviceId.trim() != id || !_lanCookLive) {
      return;
    }
    for (final entry in _tempsLookSlots.entries) {
      final colors = await AppSetupStore.loadTempsSeriesColors(id);
      final raw = colors[entry.key];
      if (raw == null || raw.trim().isEmpty) continue;
      final look = parseTempsSeriesLook(raw, const Color(0xFFEAB308));
      try {
        await applyTempsLook(
          slot: entry.value,
          colorHex: tempsSeriesColorHex(look.graph),
        );
      } catch (e) {
        LinkTrace.instance.path('temps color ${entry.value} not stored: $e');
        return;
      }
      if (_disposed || _activeControllerDeviceId.trim() != id) return;
    }
    _tempsLooksSyncedFor = id;
    LinkTrace.instance.path('temps colors stored on $id');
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
    // One look at a time. A second save used to wait on the first status
    // and then report a miss, because status never repeated the color.
    final previous = _tempsLookChain;
    final done = Completer<void>();
    _tempsLookChain = done.future;
    try {
      await previous;
      await _cookPrimary(fields, 'The controller did not take that color');
    } finally {
      if (!done.isCompleted) done.complete();
    }
  }

  Future<void> setDoorMode(bool on) async {
    await _cookPrimary(
      {'door_mode': on},
      on
          ? 'The controller did not start door mode'
          : 'The controller did not cancel door mode',
    );
  }

  Future<void> setSetpoint(double value) async {
    var next = (value / 5).round() * 5.0;
    next = next.clamp(140, 450).toDouble();
    await _applySetpoint(next);
  }

  void _armSetpointReadback(double next) {
    _setpointReadbackF = next;
    _setpointReadbackUntil = DateTime.now().add(_setpointReadbackHold);
    state.value = state.value.copyWith(setpointF: next);
  }

  void _clearSetpointReadback() {
    _setpointReadbackF = null;
    _setpointReadbackUntil = null;
  }

  double? _reportedSetpointF(Map<String, dynamic> live) {
    if (!live.containsKey('setpoint_f')) return null;
    final v = live['setpoint_f'];
    if (v is num) return v.toDouble();
    return double.tryParse('$v');
  }

  /// Keep the tapped setpoint until the controller's own `setpoint_f` matches,
  /// or until [_setpointReadbackHold] ends. The painted state is not proof:
  /// the command writes that number locally before the controller applies it,
  /// and a command acknowledgement does not end this hold.
  DeviceState _keepSetpointReadback(
    DeviceState next,
    Map<String, dynamic> live,
  ) {
    final until = _setpointReadbackUntil;
    final want = _setpointReadbackF;
    if (until == null || want == null) return next;
    final reported = _reportedSetpointF(live);
    if (reported != null && (reported - want).abs() <= 0.6) {
      _clearSetpointReadback();
      return next.copyWith(setpointF: want);
    }
    if (!DateTime.now().isBefore(until)) {
      _clearSetpointReadback();
      return next;
    }
    return next.copyWith(setpointF: want);
  }

  Future<void> _applySetpoint(double next) async {
    final gen = ++_setpointCmdGen;
    _armSetpointReadback(next);
    try {
      await _withSmokerCommand(() async {
        await _cookPrimary(
          {'setpoint_f': next},
          'Controller did not confirm setpoint ${next.round()} F',
        );
      });
    } catch (e) {
      if (gen != _setpointCmdGen) return;
      _clearSetpointReadback();
      rethrow;
    }
  }

  Future<double?> _readGrillSetpointF() async {
    final live = _grillMqtt?.live?['setpoint_f'];
    if (live is num) return live.toDouble();
    return state.value.setpointF;
  }

  Future<List<String>> _lanHttpHosts() async {
    await _refreshWriteHost();
    final out = <String>[];
    void add(String? h) {
      if (h == null) return;
      final t = h.trim();
      if (t.isEmpty || out.contains(t)) return;
      out.add(t);
    }

    final bound = (_grillMqtt?.boundHost ?? '').trim();
    if (_mqttLive && TailnetHost.isTailnetIpv4(bound)) {
      add(bound);
      return out;
    }
    if (TailnetHost.isTailnetIpv4(_host)) {
      add(_host);
      return out;
    }
    add(_writeHost);
    add(await AppSetupStore.loadLastLanIpForActiveDevice());
    add(state.value.wifiIp.trim());
    if (LanHost.isIpv4(_host)) add(_host);
    add(_host);
    add(LanHost.stripLocalSuffix(_host));
    add(LanHost.withLocalSuffix(LanHost.stripLocalSuffix(_host)));
    return out;
  }

  Future<void> toggleManualAuger() async {
    if (state.value.primeActive) {
      await cancelPrime();
      return;
    }
    final running = state.value.augerOn;
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'manual_auger': !running},
        'Controller did not confirm manual auger',
      );
    });
  }

  Future<void> toggleManualHotrod() async {
    final next = !state.value.hotrodOn;
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'manual_hotrod': next},
        'Controller did not confirm manual hotrod',
      );
    });
  }

  Future<void> toggleManualFan() async {
    final next = !state.value.fanOn;
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'fan_on': next},
        'Controller did not confirm fan',
      );
    });
  }

  Future<void> startPrime({int seconds = 90}) async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        {'prime_s': seconds},
        'Controller did not confirm prime',
      );
    });
  }

  Future<void> cancelPrime() async {
    await _withSmokerCommand(() async {
      await _cookPrimary(
        const {'prime_active': false},
        'Controller did not confirm prime cancel',
      );
    });
  }

  Future<void> _refreshManualOutputs() async {
    final augerOut = await _getBinaryAny([
      Cs1PotEntities.binaryAugerOutput,
      Cs1PotEntities.switchAugerGpio,
    ]);
    final hotrodOut = await _getBinaryAny([
      Cs1PotEntities.binaryHotrodOutput,
      Cs1PotEntities.switchHotrodGpio,
    ]);
    final augerHold = await _getBinary(Cs1PotEntities.binaryManualAugerHold);
    final hotrodHold = await _getBinary(Cs1PotEntities.binaryManualHotrodHold);
    final prime = await _getBinary(Cs1PotEntities.binaryPrimeActive);
    if (_disposed) return;
    final cur = state.value;
    state.value = cur.copyWith(
      augerOn: augerOut ?? cur.augerOn,
      hotrodOn: hotrodOut ?? cur.hotrodOn,
      manualAugerHold: augerHold ?? cur.manualAugerHold,
      manualHotrodHold: hotrodHold ?? cur.manualHotrodHold,
      primeActive: prime ?? _primeFromStatus(cur.statusMsg),
    );
  }

  static String _keepText(String? next, String current) {
    final t = next?.trim() ?? '';
    return t.isEmpty ? current : t;
  }

  DeviceState _applyWifiLiveFields(DeviceState cur, Map<String, dynamic> j) {
    if (j['wifi_sta_up'] is! bool) return cur;
    final staUp = j['wifi_sta_up'] as bool;
    if (!staUp) {
      return cur.copyWith(
        grillWifiStaUp: false,
        wifiSsid: '',
        wifiIp: '',
      );
    }
    final ssidRaw = j['wifi_ssid'];
    final ipRaw = j['wifi_ip'];
    final ssid = ssidRaw is String ? ssidRaw.trim() : '';
    final ip = ipRaw is String ? ipRaw.trim() : '';
    return cur.copyWith(
      grillWifiStaUp: true,
      wifiSsid: ssid.isNotEmpty ? ssid : cur.wifiSsid,
      wifiIp: ip.isNotEmpty ? ip : cur.wifiIp,
    );
  }

  String _wifiSsidFromHttp(String? raw, DeviceState cur) {
    if (cur.grillWifiStaUp == false) return '';
    return _keepText(raw, cur.wifiSsid);
  }

  String _wifiIpFromHttp(String? raw, DeviceState cur) {
    if (cur.grillWifiStaUp == false) return '';
    return _keepText(raw, cur.wifiIp);
  }

  String _canonicalHostFromPrefs(String? raw) {
    final n = LanHost.normalizeDisplay(raw);
    if (n == null || LanHost.isIpv4(n)) return '';
    return n;
  }

  Future<void> _reloadSavedLanHost() async {
    _savedLanHost = _canonicalHostFromPrefs(await AppSetupStore.loadTrustedHost());
  }

  void _scheduleNetworkRefresh({bool force = false}) {
    unawaited(_refreshNetworkInfo(force: force));
  }

  /// HTTP read of WiFi SSID / LAN hostname (LAN MQTT does not carry these).
  Future<void> _refreshNetworkInfo({bool force = false}) async {
    if (_disposed) return;
    if (_mqttLive && _grillMqttOnHomeBroker) {
      return;
    }
    if (!_mqttLive) {
      if (!force) return;
      final cur = state.value;
      state.value = cur.copyWith(
        wifiSsid: '',
        wifiIp: '',
        grillWifiStaUp: false,
      );
      return;
    }
    final now = DateTime.now();
    if (!force &&
        _lastNetworkHttpRefresh != null &&
        now.difference(_lastNetworkHttpRefresh!) < _networkRefreshInterval) {
      return;
    }
    if (_networkRefreshBusy) return;
    _networkRefreshBusy = true;
    try {
      if (!await _refreshSettings()) return;
      _lastNetworkHttpRefresh = now;
      final cur = state.value;
      final ssid = await _getText(Cs1PotEntities.textWifiSsid);
      final lan = await _getText(Cs1PotEntities.textLanHostname);
      final wifiIp = await _readWifiIp();
      final lanText = _keepText(lan, cur.lanHostname);
      if (lanText.isNotEmpty && !LanHost.isIpv4(lanText)) {
        _savedLanHost = LanHost.normalizeDisplay(lanText) ?? lanText;
        unawaited(_adoptGrillLanHostIfNeeded(lanText, _host));
      }
      final fw = await _getText(Cs1PotEntities.textFirmware);
      state.value = cur.copyWith(
        wifiSsid: _wifiSsidFromHttp(ssid, cur),
        lanHostname: lanText,
        wifiIp: _wifiIpFromHttp(wifiIp, cur),
        firmwareVersion: _keepText(fw, cur.firmwareVersion),
        settingsApiAvailable: true,
      );
    } catch (_) {
      // Grill HTTP may be busy; MQTT cook path still works.
    } finally {
      _networkRefreshBusy = false;
    }
  }

  Future<void> _refreshAll() async {
    final go = await _getSwitch(Cs1PotEntities.switchGo);
    final cook = await _getSelect(Cs1PotEntities.selectCookMode);
    final p = await _getSelect(Cs1PotEntities.selectP);
    final setpoint = await _getNumber(
      Cs1PotEntities.numberSetpoint,
      slug: Cs1PotEntities.slugSetpoint,
    );
    final chamber = await _getSensor(Cs1PotEntities.sensorChamber);
    final firepot = await _getSensor(Cs1PotEntities.sensorFirepot);
    final pellet = await _getSensor(Cs1PotEntities.sensorPellet);
    final status = await _getText(Cs1PotEntities.textStatus);
    final settings = await _refreshSettings();
    final tailRaw = await _getText(Cs1PotEntities.textTailnetIp);
    if (TailnetHost.isTailnetIpv4(tailRaw)) {
      await AppSetupStore.saveTailnetHost(tailRaw!);
    }
    final augerOut = await _getBinaryAny([
      Cs1PotEntities.binaryAugerOutput,
      Cs1PotEntities.switchAugerGpio,
    ]);
    final hotrodOut = await _getBinaryAny([
      Cs1PotEntities.binaryHotrodOutput,
      Cs1PotEntities.switchHotrodGpio,
    ]);
    final augerHold = await _getBinary(Cs1PotEntities.binaryManualAugerHold);
    final hotrodHold = await _getBinary(Cs1PotEntities.binaryManualHotrodHold);
    final prime = await _getBinary(Cs1PotEntities.binaryPrimeActive);
    final statusStr = status ?? state.value.statusMsg;
    final cur = state.value;
    final childproofNext = settings
        ? await _getSwitch(Cs1PotEntities.switchChildproofLock) ??
            cur.childproofLockEnabled
        : cur.childproofLockEnabled;
    state.value = cur.copyWith(
      go: go ?? cur.go,
      cookMode: (cook == null || cook.isEmpty) ? cur.cookMode : cook,
      pLevel: p ?? cur.pLevel,
      setpointF: setpoint ?? cur.setpointF,
      applyChamberF: true,
      applyFirepotF: true,
      chamberF: _cookTempF(chamber),
      firepotF: _cookTempF(firepot),
      pelletPct: pellet,
      statusMsg: statusStr,
      augerOn: augerOut ?? cur.augerOn,
      hotrodOn: hotrodOut ?? cur.hotrodOn,
      manualAugerHold: augerHold ?? cur.manualAugerHold,
      manualHotrodHold: hotrodHold ?? cur.manualHotrodHold,
      primeActive: prime ?? _primeFromStatus(statusStr),
      settingsApiAvailable: settings,
      wifiIp: _wifiIpFromHttp(await _readWifiIp(), cur),
      wifiSsid: _wifiSsidFromHttp(
        settings ? await _getText(Cs1PotEntities.textWifiSsid) : null,
        cur,
      ),
      lanHostname: settings
          ? await _getText(Cs1PotEntities.textLanHostname) ?? ''
          : '',
      firmwareVersion:
          settings ? await _getText(Cs1PotEntities.textFirmware) ?? '' : '',
      unitsFahrenheit: settings
          ? (_userChoseCelsius
              ? await _getSwitch(Cs1PotEntities.switchUnitsF) ??
                  state.value.unitsFahrenheit
              : true)
          : state.value.unitsFahrenheit,
      themeDark: settings
          ? await _getSwitch(Cs1PotEntities.switchThemeDark) ??
              state.value.themeDark
          : state.value.themeDark,
      brightnessPct: settings
          ? await _getNumber(Cs1PotEntities.numberBrightness) ??
              state.value.brightnessPct
          : state.value.brightnessPct,
      relightF: settings
          ? await _getNumber(Cs1PotEntities.numberRelightF) ??
              state.value.relightF
          : state.value.relightF,
      chamberCalOffsetF: settings
          ? await _getNumber(Cs1PotEntities.numberChamberCalOffsetF) ??
              state.value.chamberCalOffsetF
          : state.value.chamberCalOffsetF,
      pelletWarnPct: settings
          ? await _getNumber(Cs1PotEntities.numberPelletWarn) ??
              state.value.pelletWarnPct
          : state.value.pelletWarnPct,
      pelletCalEmptyMm: settings
          ? await _getNumber(Cs1PotEntities.numberPelletCalEmpty) ??
              state.value.pelletCalEmptyMm
          : state.value.pelletCalEmptyMm,
      pelletCalFullMm: settings
          ? await _getNumber(Cs1PotEntities.numberPelletCalFull) ??
              state.value.pelletCalFullMm
          : state.value.pelletCalFullMm,
      pelletTofEnabled: settings
          ? await _getSwitch(Cs1PotEntities.switchPelletTof) ??
              state.value.pelletTofEnabled
          : state.value.pelletTofEnabled,
      childproofLockEnabled: childproofNext,
    );
    state.value = _keepChildproofHold(state.value);
    _notifyChildproofEnabledIfNeeded(cur.childproofLockEnabled, childproofNext);
  }

  /// Live cook fields only (panel <-> phone). Settings stay on the slower full refresh.
  Future<void> _refreshCookSnapshot() async {
    if (!cookPathLive && !_mqttLive) return;
    final go = await _getSwitch(Cs1PotEntities.switchGo);
    final cook = await _getSelect(Cs1PotEntities.selectCookMode);
    final p = await _getSelect(Cs1PotEntities.selectP);
    final setpoint = await _getNumber(
      Cs1PotEntities.numberSetpoint,
      slug: Cs1PotEntities.slugSetpoint,
    );
    final chamber = await _getSensor(Cs1PotEntities.sensorChamber);
    final firepot = await _getSensor(Cs1PotEntities.sensorFirepot);
    final pellet = await _getSensor(Cs1PotEntities.sensorPellet);
    final status = await _getText(Cs1PotEntities.textStatus);
    final augerOut = await _getBinaryAny([
      Cs1PotEntities.binaryAugerOutput,
      Cs1PotEntities.switchAugerGpio,
    ]);
    final hotrodOut = await _getBinaryAny([
      Cs1PotEntities.binaryHotrodOutput,
      Cs1PotEntities.switchHotrodGpio,
    ]);
    final augerHold = await _getBinary(Cs1PotEntities.binaryManualAugerHold);
    final hotrodHold = await _getBinary(Cs1PotEntities.binaryManualHotrodHold);
    final prime = await _getBinary(Cs1PotEntities.binaryPrimeActive);
    final cloud = await _getBinary(Cs1PotEntities.binaryCloudMqttLinked);
    final ha = await _getBinary(Cs1PotEntities.binaryHaApiLinked);
    final ble = await _getBinary(Cs1PotEntities.binaryBleClientLinked);
    final phoneLan = await _getBinary(Cs1PotEntities.binaryPhoneLanLinked);
    final statusStr = status ?? state.value.statusMsg;
    if (_disposed) return;
    final cur = state.value;
    state.value = cur.copyWith(
      go: go ?? cur.go,
      cookMode: (cook == null || cook.isEmpty) ? cur.cookMode : cook,
      pLevel: p ?? cur.pLevel,
      setpointF: setpoint ?? cur.setpointF,
      applyChamberF: true,
      applyFirepotF: true,
      chamberF: _cookTempF(chamber),
      firepotF: _cookTempF(firepot),
      pelletPct: pellet ?? cur.pelletPct,
      statusMsg: statusStr,
      augerOn: augerOut ?? cur.augerOn,
      hotrodOn: hotrodOut ?? cur.hotrodOn,
      manualAugerHold: augerHold ?? cur.manualAugerHold,
      manualHotrodHold: hotrodHold ?? cur.manualHotrodHold,
      primeActive: prime ?? _primeFromStatus(statusStr),
      cloudConnected: cloud ?? cur.cloudConnected,
      haApiLinked: ha ?? cur.haApiLinked,
      bleClientLinked: ble ?? cur.bleClientLinked,
      phoneLanLinked: phoneLan ?? cur.phoneLanLinked,
    );
    _publishLinkPaths();
  }

  Future<bool> _refreshSettings() async {
    final probe = await _getJson(_entityUri('switch', Cs1PotEntities.switchUnitsF));
    return probe != null;
  }

  Future<void> _startEvents() async {
    final request = http.Request('GET', Uri.parse('$baseUrl/events'));
    request.headers['Accept'] = 'text/event-stream';
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      throw Exception('SSE ${response.statusCode}');
    }
    final buffer = StringBuffer();
    _eventsSub = response.stream.listen((chunk) {
      buffer.write(utf8.decode(chunk, allowMalformed: true));
      var text = buffer.toString().replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      var splitAt = text.indexOf('\n\n');
      while (splitAt >= 0) {
        final block = text.substring(0, splitAt);
        text = text.substring(splitAt + 2);
        splitAt = text.indexOf('\n\n');
        _handleSseBlock(block);
      }
      buffer
        ..clear()
        ..write(text);
    }, onError: (_) {
      _onStreamLost();
    }, onDone: _onStreamLost);
    _maybePulsePhoneLanLink();
  }

  void _onStreamLost() {
    if (_disposed || _intentionalDisconnect) return;
    state.value = state.value.copyWith(connected: false);
    _markDisconnectedReconnecting();
    _schedulePersistentReconnect();
  }

  void _handleSseBlock(String block) {
    final lines = block.split('\n');
    String? eventType;
    final dataParts = <String>[];
    for (final line in lines) {
      if (line.startsWith('event:')) {
        eventType = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        dataParts.add(line.substring(5).trim());
      }
    }
    if (eventType == 'ping') {
      _maybePulsePhoneLanLink();
      return;
    }
    if (!block.contains('data:')) return;
    if (eventType != null &&
        eventType != 'state' &&
        eventType != 'state_detail_all') {
      return;
    }
    if (dataParts.isEmpty) return;
    try {
      final j = jsonDecode(dataParts.join('\n'));
      if (j is! Map<String, dynamic>) return;
      _applyEventJson(j);
    } catch (_) {
      // ignore malformed chunks
    }
  }

  bool _sseIsCook(Map<String, dynamic> j) {
    return _matchesEntity(j, 'switch', Cs1PotEntities.switchGo) ||
        _matchesEntity(j, 'switch', 'System ON/OFF') ||
        _matchesEntity(j, 'select', Cs1PotEntities.selectCookMode) ||
        _matchesEntity(j, 'select', Cs1PotEntities.selectP) ||
        _matchesEntity(j, 'number', Cs1PotEntities.numberSetpoint) ||
        _matchesEntity(j, 'sensor', Cs1PotEntities.sensorChamber) ||
        _matchesEntity(j, 'sensor', Cs1PotEntities.sensorFirepot) ||
        _matchesEntity(j, 'text_sensor', Cs1PotEntities.textStatus) ||
        _matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryAugerOutput) ||
        _matchesEntity(j, 'switch', Cs1PotEntities.switchAugerGpio) ||
        _matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryHotrodOutput) ||
        _matchesEntity(j, 'switch', Cs1PotEntities.switchHotrodGpio);
  }

  void _applyEventJson(Map<String, dynamic> j) {
    if (_mqttLive && _sseIsCook(j)) return;
    final value = j['value'];
    final stateStr = (j['state'] as String?)?.trim();
    final cur = state.value;

    if (_matchesEntity(j, 'switch', Cs1PotEntities.switchGo) ||
        _matchesEntity(j, 'switch', 'System ON/OFF')) {
      final on = _asBool(value, stateStr);
      if (on != null) {
        state.value = cur.copyWith(go: on);
      }
      return;
    }
    if (_matchesEntity(j, 'select', Cs1PotEntities.selectCookMode)) {
      final s = stateStr ?? (value is String ? value.trim() : '');
      if (s.isNotEmpty) {
        state.value = cur.copyWith(cookMode: s);
      }
      return;
    }
    if (_matchesEntity(j, 'select', Cs1PotEntities.selectP)) {
      final s = stateStr ?? (value is String ? value.trim() : '');
      if (s.isNotEmpty) state.value = cur.copyWith(pLevel: s);
      return;
    }
    if (_matchesEntity(j, 'number', Cs1PotEntities.numberSetpoint)) {
      final n = _asDouble(value) ?? _asDouble(stateStr);
      if (n != null) {
        state.value = cur.copyWith(setpointF: n);
      }
      return;
    }
    if (_matchesEntity(j, 'sensor', Cs1PotEntities.sensorChamber)) {
      final n = _asDouble(value);
      if (n != null) state.value = cur.copyWith(chamberF: n);
      return;
    }
    if (_matchesEntity(j, 'sensor', Cs1PotEntities.sensorFirepot)) {
      final n = _asDouble(value);
      if (n != null) state.value = cur.copyWith(firepotF: n);
      return;
    }
    if (_matchesEntity(j, 'sensor', Cs1PotEntities.sensorPellet)) {
      final n = _asDouble(value);
      if (n != null) state.value = cur.copyWith(pelletPct: n);
      return;
    }
    if (_matchesEntity(j, 'sensor', Cs1PotEntities.sensorPelletDistanceMm)) {
      final n = _asDouble(value);
      if (n != null) state.value = cur.copyWith(pelletDistanceMm: n);
      return;
    }
    if (_matchesEntity(j, 'text_sensor', Cs1PotEntities.textStatus)) {
      final s = stateStr ?? (value is String ? value : null);
      if (s != null) {
        final priming = _primeFromStatus(s);
        state.value = cur.copyWith(
          statusMsg: s.trim(),
          primeActive: priming ? true : cur.primeActive,
        );
      }
      return;
    }
    if (_matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryPrimeActive)) {
      final on = _asBool(value, stateStr);
      if (on != null) state.value = cur.copyWith(primeActive: on);
      return;
    }
    if (_matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryManualAugerHold)) {
      final on = _asBool(value, stateStr);
      if (on != null) {
        state.value = cur.copyWith(manualAugerHold: on);
      }
      return;
    }
    if (_matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryManualHotrodHold)) {
      final on = _asBool(value, stateStr);
      if (on != null) {
        state.value = cur.copyWith(manualHotrodHold: on);
      }
      return;
    }
    if (_matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryAugerOutput) ||
        _matchesEntity(j, 'switch', Cs1PotEntities.switchAugerGpio)) {
      final on = _asBool(value, stateStr);
      if (on != null) state.value = cur.copyWith(augerOn: on);
      return;
    }
    if (_matchesEntity(j, 'binary_sensor', Cs1PotEntities.binaryHotrodOutput) ||
        _matchesEntity(j, 'switch', Cs1PotEntities.switchHotrodGpio)) {
      final on = _asBool(value, stateStr);
      if (on != null) state.value = cur.copyWith(hotrodOn: on);
    }
  }

  static bool _matchesEntity(
    Map<String, dynamic> j,
    String domain,
    String name,
  ) {
    final id = (j['id'] as String?) ?? '';
    final nameId = (j['name_id'] as String?) ?? '';
    final entityName = (j['name'] as String?) ?? '';
    final jsonDomain = (j['domain'] as String?) ?? '';
    final slug = _entitySlug(name);
    if (nameId == '$domain/$name') return true;
    if (id == '$domain/$name') return true;
    if (id == '$domain-$slug') return true;
    if (jsonDomain == domain && entityName == name) return true;
    if (entityName == name && id.startsWith(domain)) return true;
    return false;
  }

  static String _entitySlug(String name) {
    return name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  static bool? _asBool(dynamic value, String? state) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final s = (state ?? value?.toString() ?? '').trim().toLowerCase();
    if (s == 'on' || s == 'true') return true;
    if (s == 'off' || s == 'false') return false;
    return null;
  }

  static bool _primeFromStatus(String status) {
    return status.toLowerCase().startsWith('priming');
  }

  Future<bool?> _getBinary(String name) async {
    for (final n in <String>[
      name,
      if (name.contains('/')) name.replaceAll('/', '\u2044'),
    ]) {
      final j = await _getJson(_entityUri('binary_sensor', n));
      if (j != null) {
        return _asBool(j['value'], j['state'] as String?);
      }
      final sj = await _getJson(_entityUri('switch', n));
      if (sj != null) {
        return _asBool(sj['value'], sj['state'] as String?);
      }
    }
    return null;
  }

  Future<bool?> _getBinaryAny(List<String> names) async {
    for (final n in names) {
      final v = await _getBinary(n);
      if (v != null) return v;
    }
    return null;
  }

  Future<void> _postSwitch(String name, String action) async {
    final candidates = <String>[
      name,
      // ESPHome 2026.5+ sanitizes '/' in names to U+2044 for web URLs.
      if (name.contains('/')) name.replaceAll('/', '\u2044'),
    ];
    Object? lastErr;
    for (final n in candidates) {
      final uri = _entityUri('switch', n, action);
      final r = await _post(uri);
      if (r.statusCode == 200) {
        return;
      }
      lastErr = 'switch $action ${r.statusCode}';
    }
    throw Exception(lastErr ?? 'switch $action failed');
  }

  Future<void> _postNumber(String name, double value, {String? slug}) async {
    final q = _numberQueryValue(value);
    Object? lastErr;
    for (final n in _numberNameCandidates(name, slug: slug)) {
      final uri = _entityUri('number', n, 'set').replace(
        queryParameters: {'value': q},
      );
      final r = await _post(uri);
      if (r.statusCode == 200) {
        return;
      }
      lastErr = 'number set ${r.statusCode}';
    }
    throw Exception(lastErr ?? 'number set failed');
  }

  Future<void> _postNumberSlug(String objectId, double value) async {
    await _postNumber(objectId, value, slug: objectId);
  }

  static List<String> _numberNameCandidates(String name, {String? slug}) {
    final out = <String>[];
    void add(String? s) {
      if (s == null || s.isEmpty) return;
      if (!out.contains(s)) out.add(s);
    }

    add(slug);
    add(name);
    add(_entitySlug(name));
    if (name.contains('/')) add(name.replaceAll('/', '\u2044'));
    return out;
  }

  static String _numberQueryValue(double value) {
    final r = value.roundToDouble();
    if ((value - r).abs() < 0.001) {
      return r.round().toString();
    }
    return value.toString();
  }

  Future<List<String>> _postHosts() => _lanHttpHosts();

  /// ESPHome reads `value` / `option` from the query or a form body.
  /// iOS drops a zero-length POST, so the form body is what the controller applies.
  static String _commandBody(Uri uri) {
    if (uri.query.isNotEmpty) return uri.query;
    return 'ok=1';
  }

  Future<http.Response> _post(Uri uri) async {
    final form = _commandBody(uri);

    Future<http.Response> dartPost(Uri u) => _cmd
        .post(
          u,
          body: form,
          headers: const {
            'Content-Type': 'application/x-www-form-urlencoded',
          },
        )
        .timeout(const Duration(seconds: 6));

    Future<http.Response?> tryHost(String host) async {
      final u = uri.replace(scheme: 'http', host: host, port: _port);
      try {
        final dart = await dartPost(u);
        if (dart.statusCode == 200) return dart;
      } catch (_) {
        // native URLSession below
      }
      final nativeCode = await TailscalePlatform.postDirectHttp(
        url: u.toString(),
        body: form,
      );
      if (nativeCode == 200) {
        return http.Response('', 200);
      }
      if (nativeCode != null && nativeCode > 0) {
        return http.Response('', nativeCode);
      }
      return null;
    }

    if (_host.isEmpty) {
      return dartPost(uri);
    }

    Object? lastCode;
    for (final h in await _postHosts()) {
      try {
        final r = await tryHost(h);
        if (r != null && r.statusCode == 200) {
          if (LanHost.isIpv4(h)) _writeHost = h;
          return r;
        }
        if (r != null) lastCode = r.statusCode;
      } catch (_) {
        // try next host
      }
    }
    if (lastCode is int) {
      return http.Response('', lastCode);
    }
    return dartPost(uri);
  }

  Future<void> _postButton(String name, {String? slug}) async {
    final candidates = <String>[
      if (slug != null && slug.isNotEmpty) slug,
      name,
      if (name.contains('/')) name.replaceAll('/', '\u2044'),
    ];
    Object? lastErr;
    for (final n in candidates) {
      final uri = _entityUri('button', n, 'press');
      // web_server returns 411 unless POST has a body (even empty).
      final r = await _post(uri).timeout(const Duration(seconds: 12));
      if (r.statusCode == 200) {
        return;
      }
      lastErr = 'button press ${r.statusCode}';
    }
    throw Exception(lastErr ?? 'button press failed');
  }

  Future<bool?> _getSwitch(String name) async {
    for (final n in <String>[
      name,
      if (name.contains('/')) name.replaceAll('/', '\u2044'),
    ]) {
      final j = await _getJson(_entityUri('switch', n));
      if (j != null) {
        return _asBool(j['value'], j['state'] as String?);
      }
    }
    return null;
  }

  Future<String?> _getSelect(String name) async {
    final j = await _getJson(_entityUri('select', name));
    final s = (j?['state'] as String?)?.trim();
    if (s != null && s.isNotEmpty) return s;
    final v = j?['value'];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    return null;
  }

  Future<double?> _getNumber(String name, {String? slug}) async {
    for (final n in _numberNameCandidates(name, slug: slug)) {
      final j = await _getJson(_entityUri('number', n));
      final v = _asDouble(j?['value']);
      if (v != null) return v;
    }
    return null;
  }

  Future<double?> _getSensor(String name) async {
    final j = await _getJson(_entityUri('sensor', name));
    return _asDouble(j?['value']);
  }

  Future<String?> _readWifiIp() async {
    for (final name in [Cs1PotEntities.textWifiIp, 'wifi_ip_address']) {
      final reported = await _getText(name);
      final ip = reported?.trim() ?? '';
      if (LanHost.isIpv4(ip)) {
        _writeHost = ip;
        return ip;
      }
    }
    return null;
  }

  Future<String?> _getText(String name) async {
    final j = await _getJson(_entityUri('text_sensor', name));
    final s = (j?['state'] as String?)?.trim();
    return s == null || s.isEmpty ? null : s;
  }

  Future<Map<String, dynamic>?> _getJson(Uri uri) async {
    final primary = _apiHost();
    final first = await _getJsonAt(
      uri.replace(scheme: 'http', host: primary, port: _port),
    );
    if (first != null) return first;
    for (final h in await _lanHttpHosts()) {
      if (h == primary) continue;
      final j = await _getJsonAt(uri.replace(scheme: 'http', host: h, port: _port));
      if (j != null) return j;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _getJsonAt(Uri uri) async {
    try {
      final r = await _cmd.get(uri).timeout(const Duration(seconds: 6));
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body);
        if (j is Map<String, dynamic>) {
          final host = uri.host;
          if (LanHost.isIpv4(host)) _writeHost = host;
          return j;
        }
      }
    } catch (_) {
      // native URLSession below
    }
    final native = await TailscalePlatform.getDirectHttp(url: uri.toString());
    if (native.statusCode == 200 && native.body.isNotEmpty) {
      try {
        final j = jsonDecode(native.body);
        if (j is Map<String, dynamic>) {
          final host = uri.host;
          if (LanHost.isIpv4(host)) _writeHost = host;
          return j;
        }
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static double? _asDouble(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim());
    return null;
  }
}
