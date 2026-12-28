import 'ha/ha_grill_list_row.dart';
import 'ha/ha_integration_about.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cook_alert.dart';
import 'link_capabilities.dart';
import 'firmware_catalog.dart';
import 'command_path_prompt.dart';
import 'models/device_state.dart';
import 'phone_link_policy.dart';
import 'portal_api.dart';
import 'portal_mqtt_debug_client.dart';
import 'portal_smoker_push.dart';

/// Read-only [EsphomeLink] for the consumer portal Flutter web live view.
class EsphomeLink {
  final ValueNotifier<DeviceState> state = ValueNotifier(DeviceState.empty);
  final ValueNotifier<UpdateCheck> updateCheck = ValueNotifier(UpdateCheck.empty);
  final ValueNotifier<GrillFirmwareAlert?> grillFirmwareAlert = ValueNotifier(null);
  final ValueNotifier<int> grillFirmwareUpdateUiSignal = ValueNotifier(0);
  final ValueNotifier<bool> firmwareScreenOpen = ValueNotifier(false);
  final ValueNotifier<bool> firmwareUpdateActive = ValueNotifier(false);
  final ValueNotifier<String> updateNotice = ValueNotifier('');
  final ValueNotifier<CookAlert?> cookAlert = ValueNotifier(null);
  final ValueNotifier<int> tempsLookTick = ValueNotifier(0);
  bool tempsLookFromController = false;
  List<String> probeNamesLive = const ['', '', '', ''];
  List<String> tempsColorsLive = const ['', '', '', '', '', '', ''];
  List<String> tempsBarsLive = const ['', '', '', ''];
  /// Per-probe Alert-at on/off the controller reports (P1 to P4).
  List<bool> tempsAlertsLive = const [false, false, false, false];
  var tempsAlertFromController = false;

  /// Portal All Temps (integration probes). Only the HA panel link uses it.
  Future<Map<String, dynamic>?> fetchAllTemps({bool refresh = false}) async => null;

  Future<bool> portalSignedIn() async => false;
  final ValueNotifier<CommandPathSettings> commandPath =
      ValueNotifier(const CommandPathSettings());
  final ValueNotifier<CommandPathPrompt?> pathPrompt = ValueNotifier(null);

  bool get viewOnly => true;

  /// Portal view never sends cook or recipe commands.
  bool get controlLocked => true;
  LinkCapabilities get capabilities => LinkCapabilities.portalWeb;
  bool get isEmbedded => false;
  Object? get alertsSettings => null;
  final ValueNotifier<int> controllerSwitchTick = ValueNotifier(0);
  String get grillStorageId => _deviceId;
  String _deviceId = '';

  String? get haEntryId => null;

  Map<String, dynamic>? get latestLive => null;

  Future<void> haPublishCmd(Map<String, dynamic> fields) async {}

  Future<HaIntegrationAbout> fetchIntegrationAbout({bool refresh = false}) async =>
      HaIntegrationAbout.empty;

  Future<PortalRecipeList> fetchHaRecipes() async =>
      const PortalRecipeList.failed('HA recipes unavailable');

  Future<List<HaGrillListRow>> listGrills() async => const [];

  Future<void> startHaPanel({required String entryId}) async {}

  Future<void> removeGrill(String entryId) async {
    throw UnsupportedError(
      'removeGrill is only available on the Home Assistant panel',
    );
  }

  Future<void> deployHaRecipe(String recipeId) async {}

  Future<String?> completeGrillFirmwareAlert({required bool startUpdate}) async =>
      null;

  Future<void> ackCookAlert() async {
    cookAlert.value = null;
  }

  PortalMqttDebugClient? _feed;
  Timer? _statusTimer;
  var _disposed = false;

  bool get cookPathLive => _feed?.isConnected == true && state.value.connected;

  bool get grillCookSynced => state.value.grillDataLive;

  bool get commandTargetVerified => true;

  bool get controllerIdentityMismatch => false;

  void clearCookStateForControllerSwitch() {}

  bool get lanCookPathLive => false;

  bool get bleLinkUp => false;

  Future<void> checkCloudVersions() async {}

  void schedulePortalVersionCheckIfReady({bool force = false}) {}

  Future<String?> startGrillFirmwareUpdate({String target = 'both'}) async =>
      'Updates run from the phone app.';

  Future<String?> applyControllerDisplayName(String name) async =>
      'View only';

  Future<String?> waitForPortalRenameSync(String name) async =>
      'View only';

  Future<void> pushGrillPortalCloudCreds(
    Map<String, dynamic> creds, {
    PortalPushOptions options = PortalSmokerPush.resendPush,
  }) async {}

  Future<bool> attemptGrillFactoryReset() async => false;

  Future<void> clearPhoneSetupForReprovision() async {}

  Future<void> applyUnitsDisplayPreference(bool fahrenheit) async {}

  Future<void> applyHomeAssistantBaseUrlToGrill(
    String raw, {
    int? lanWsPort,
  }) async {}

  String get homeStatusText {
    final s0 = state.value;
    final terminal = firmwareNoteIsTerminal(s0.fwUpdateNote);
    final step = firmwareStepActive(fwProgress: s0.fwProgress, fwUpdateNote: s0.fwUpdateNote);
    final starting = firmwareUpdateActive.value && !terminal && s0.fwProgress < 0;
    if (step || starting) return '';
    final s = state.value;
    if (!s.connected) return 'Connecting…';
    final msg = s.statusMsg.trim();
    if (msg.isNotEmpty) return msg;
    return 'Ready - press Heat or Smoke to start';
  }

  void notePortalDisplayName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || _disposed) return;
    if (state.value.smokerDisplayName == trimmed) return;
    state.value = state.value.copyWith(smokerDisplayName: trimmed);
  }

  Future<void> restoreConfiguredHost() async {}

  void clearLiveTempsUntilValid() {}
  void resetGrillDisplayForLaunch() {}

  void setDemoPaused(bool paused) {}

  void syncClockOnAppOpen() {}

  Future<void> startPortalWebLive({required String deviceId}) async {
    if (_disposed) return;
    _deviceId = deviceId.trim();
    final base = Uri.base;
    final mount = _portalMountFromUri(base);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = Uri.parse(
      '$wsScheme://${base.authority}$mount/ws/mqtt-debug?device=${Uri.encodeComponent(deviceId)}',
    );
    _feed = PortalMqttDebugClient(onLive: _onMqtt);
    await _feed!.connect(wsUri, deviceId: deviceId);
    _statusTimer?.cancel();
    unawaited(_pullLiveStatus());
    _statusTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pullLiveStatus());
    });
    state.value = state.value.copyWith(
      connected: true,
      grillDataLive: true,
      cloudConnected: true,
      portalCloudVisible: true,
      portalCloudUp: true,
      linkLabel: 'Portal live',
      activePath: 'lan',
      grillWifiStaUp: true,
      lanHostname: _deviceId,
    );
  }

  static String _portalMountFromUri(Uri base) {
    final path = base.path;
    final idx = path.indexOf('/live/');
    if (idx > 0) return path.substring(0, idx);
    return '/1pot';
  }

  void _onMqtt(Map<String, dynamic> j) => _onLive(j);

  Future<void> _pullLiveStatus() async {
    try {
      final rows = await PortalApi().fetchLiveStatus();
      if (_disposed) return;
      final want = _deviceId.toLowerCase();
      for (final row in rows) {
        final id = row['device_id'];
        if (id is! String || id.toLowerCase() != want) continue;
        final next = <String, dynamic>{};
        final mode = row['last_mode'];
        if (mode is String && mode.trim().isNotEmpty) next['mode'] = mode.trim();
        final pit = row['pit_f'];
        if (pit is num) next['pit_f'] = pit;
        final set = row['setpoint_f'];
        if (set is num) next['setpoint_f'] = set;
        if (row.containsKey('firepot_tc')) {
          next['firepot_tc'] = row['firepot_tc'] == true;
        }
        final pot = row['firepot_f'];
        if (row['firepot_tc'] == true && pot is num) next['firepot_f'] = pot;
        final level = row['smoke_level'];
        if (level is String && level.trim().isNotEmpty) {
          next['p_level'] = level.trim();
        }
        if (next.isNotEmpty) _onLive(next);
        return;
      }
    } catch (_) {}
  }

  void _onLive(Map<String, dynamic> j) {
    if (_disposed) return;
    final cur = state.value;
    double? numOf(String key) {
      final v = j[key];
      return v is num ? v.toDouble() : null;
    }
    var go = j['go'] is bool ? j['go'] as bool : cur.go;
    var cookMode = j['cook_mode'] is String ? j['cook_mode'] as String : cur.cookMode;
    final mode = j['mode'];
    if (mode is String && j['cook_mode'] is! String) {
      switch (mode.trim()) {
        case 'hold':
          if (j['go'] is! bool) go = true;
          cookMode = 'Heat';
        case 'smoke_all':
          if (j['go'] is! bool) go = true;
          cookMode = 'Smoke';
        case 'off':
          if (j['go'] is! bool) go = false;
      }
    }
    var recipeWaiting = cur.recipeWaiting;
    var recipeName = cur.recipeWaitingName;
    var recipeId = cur.recipeId;
    var recipeStatus = cur.recipeStatus;
    var recipeStep = cur.recipeStep;
    var recipeStepCount = cur.recipeStepCount;
    var recipeRemaining = cur.recipeRemainingS;
    var recipeWaitTemp = cur.recipeWaitTemp;
    var recipeSuspended = cur.recipeSuspended;
    if (j.containsKey('recipe')) {
      final recipe = j['recipe'];
      if (recipe is Map) {
        final statusRaw = recipe['status']?.toString().trim() ?? '';
        recipeStatus = statusRaw == 'completed' ? 'done' : statusRaw;
        recipeWaiting = recipeStatus == 'waiting';
        final id = recipe['id']?.toString().trim() ?? '';
        final name = recipe['name']?.toString().trim() ?? '';
        recipeId = id;
        recipeName = name.isNotEmpty ? name : id;
        final step = recipe['step_index'];
        if (step is num) recipeStep = step.round();
        final count = recipe['step_count'];
        if (count is num) recipeStepCount = count.round();
        final left = recipe['remaining_s'];
        if (left is num) recipeRemaining = left.round();
        recipeWaitTemp = recipe['wait_temp'] == true;
        recipeSuspended = recipe['suspended'] == true;
      } else {
        recipeWaiting = false;
        recipeName = '';
        recipeId = '';
        recipeStatus = '';
        recipeStep = 0;
        recipeStepCount = 0;
        recipeRemaining = -1;
        recipeWaitTemp = false;
        recipeSuspended = false;
      }
    }
    final pit = numOf('pit_f') ?? numOf('chamber_f') ?? numOf('temp_f');
    final firepot = numOf('firepot_f');
    var firepotTc = cur.firepotTc;
    final sensor = portalFirepotSensor(j);
    if (sensor != null) firepotTc = sensor;
    state.value = cur.copyWith(
      connected: true,
      grillDataLive: true,
      cloudConnected: true,
      portalCloudVisible: true,
      portalCloudUp: true,
      linkLabel: 'Portal live',
      activePath: 'lan',
      firepotTc: firepotTc,
      grillWifiStaUp: j['wifi_sta_up'] == false ? false : true,
      wifiIp: j['wifi_ip'] is String ? j['wifi_ip'] as String : cur.wifiIp,
      go: go,
      cookMode: cookMode,
      pLevel: j['p_level'] is String ? j['p_level'] as String : cur.pLevel,
      setpointF: numOf('setpoint_f') ?? cur.setpointF,
      chamberF: pit == null || pit <= 0 || pit >= 1200 ? cur.chamberF : pit,
      firepotF: firepot == null || firepot <= 0 || firepot >= 1200
          ? cur.firepotF
          : firepot,
      statusMsg: j['status_msg'] is String
          ? j['status_msg'] as String
          : (j['status'] is String ? j['status'] as String : cur.statusMsg),
      augerOn: j['auger_on'] is bool ? j['auger_on'] as bool : cur.augerOn,
      hotrodOn: j['hotrod_on'] is bool ? j['hotrod_on'] as bool : cur.hotrodOn,
      fanOn: j['fan_on'] is bool ? j['fan_on'] as bool : cur.fanOn,
      recipeWaiting: recipeWaiting,
      recipeWaitingName: recipeName,
      recipeId: recipeId,
      recipeStatus: recipeStatus,
      recipeStep: recipeStep,
      recipeStepCount: recipeStepCount,
      recipeRemainingS: recipeRemaining,
      recipeWaitTemp: recipeWaitTemp,
      recipeSuspended: recipeSuspended,
      smokerDisplayName: j['smoker_display_name'] is String
          ? (j['smoker_display_name'] as String).trim()
          : cur.smokerDisplayName,
      firmwareVersion: j['fw_s3'] is String ? j['fw_s3'] as String : cur.firmwareVersion,
    );
  }

  Future<void> powerOff() async {}

  Future<void> engageCookMode(String mode) async {}

  Future<void> applyTempsLook({
    required String slot,
    String? name,
    String? colorHex,
    String? bars,
    bool? alertOn,
    double? alertF,
    bool reset = false,
  }) async {}

  Future<void> setMeatProbe({
    required int index,
    bool? on,
    double? calF,
    int? profileId,
  }) async {}

  Future<void> setMeatProbeCurve({
    required int slot,
    required String name,
    required double a,
    required double b,
    required double c,
  }) async {}

  Future<void> setMeatCalStep({
    required int probeIndex,
    required String step,
    double? tempF,
    int? slot,
  }) async {
    throw Exception('Controller did not confirm the calibration');
  }

  Future<void> setMeatCalName({required int slot, required String name}) async {}

  Future<void> setDoorMode(bool on) async {}

  Future<void> setSetpoint(double value) async {}

  Future<void> setPLevel(String level) async {}

  bool get grillMqttLive => cookPathLive;

  bool get homeLanTelemetryReady => false;

  String get liveMqttDeviceId => _deviceId;

  String get liveSmokerDisplayName => state.value.smokerDisplayName.trim();

  Future<void> _cookOnController() async {
    throw Exception('That runs on the controller.');
  }

  Future<void> loadRecipe(String recipeId) => _cookOnController();

  Future<void> startWaitingRecipe() => _cookOnController();

  Future<void> cancelWaitingRecipe() => _cookOnController();

  Future<void> suspendRecipe() => _cookOnController();

  Future<void> resumeRecipe() => _cookOnController();

  Future<void> skipRecipe() => _cookOnController();

  Future<void> ackRecipe() => _cookOnController();

  Future<void> continueRecipe() => _cookOnController();

  Future<void> markRecipeSkip(int step) => _cookOnController();

  Future<void> clearRecipeSkip(int step) => _cookOnController();

  bool get splitLanLive => false;

  String get connectionBannerMessage => '';

  Future<String> refreshCloudNow() async => 'View only';

  Future<void> toggleManualFan() async {}

  Future<void> toggleManualAuger() async {}

  Future<void> toggleManualHotrod() async {}

  Future<void> resetPanelScreen() async {}

  Future<void> setCookDiag(bool on) async {}

  Future<void> setUseBleForLocal(bool on) async {}

  Future<bool> enableBluetoothForWifiChange() async => false;

  void startBackgroundReconnect() {}

  Future<void> dispose() async {
    _disposed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    await _feed?.close();
    _feed = null;
  }
}
