/// How the phone picks a cook path.
///
/// Wi-Fi to the grill broker is first for status and commands.
/// BLE is used only when its switch is on, GATT is up, and Wi-Fi is down.
/// The user's Tailscale VPN carries commands only after those two are down.
/// Live status in that case comes from the 1-Pot cloud feed, not the VPN.
abstract final class PhoneLinkPolicy {
  /// RSSI at or above: worth opening GATT when the BLE switch is on.
  static const controlEnterRssi = -70;

  /// RSSI below: drop a latched BLE session's "strong" hold.
  static const controlExitRssi = -78;

  static const localOnlyKeys = {
    'units_f',
    'brightness_pct',
    'backlight_sleep_min',
    'tz_id',
    'relight_f',
    'chamber_cal_offset_f',
    'pellet_warn_pct',
    'pellet_empty_mm',
    'pellet_full_mm',
    'pellet_tof_enabled',
    'resume_power_loss',
    'resume_max_s',
    'cook_diag',
    'recipe_start',
    'recipe_cancel',
    'recipe_suspend',
    'recipe_resume',
    'recipe_skip',
    'recipe_continue',
    'recipe_skip_at',
    'recipe_skip_clear',
    'recipe_load',
    'factory_reset',
    'panel_reset',
  };

  static bool rssiStrongEnough(int rssi) => rssi >= controlEnterRssi;

  static bool rssiTooWeak(int rssi) => rssi < controlExitRssi;

  static bool isLocalOnly(Map<String, dynamic> fields) {
    for (final key in fields.keys) {
      if (localOnlyKeys.contains(key)) return true;
    }
    return false;
  }

  /// VPS MQTT stays up for the whole time the app is in front, including when
  /// home Wi-Fi or BLE is carrying the cook. Cook fields still come from that
  /// local path. The socket closes when the app backgrounds, Send cook data is
  /// off, or email is not confirmed.
  ///
  /// Send cook data also drives the controller's cloud MQTT enable bit
  /// (`mqtt_enable` / `cloud_en`). The phone reader alone is not enough.
  ///
  /// [lanCookLive], [bleCookLive], and [refreshHold] stay in the signature so
  /// callers do not change. They do not close this socket.
  ///
  /// Portal REST (my-devices, whoami) is throttled separately
  /// ([PortalHttpPolicy.minInterval]); it must not poll cook status on LAN/BLE.
  static bool cloudDownlinkWanted({
    required bool appForeground,
    required bool sendCookData,
    required bool emailVerified,
    required bool lanCookLive,
    required bool bleCookLive,
    required bool refreshHold,
  }) {
    if (!appForeground || !sendCookData || !emailVerified) return false;
    return true;
  }

  /// How often Wi-Fi, Bluetooth, and VPN are tried again during cloud view.
  static const cloudViewRetestEvery = Duration(seconds: 10);

  static const cloudViewLockedMessage =
      'Cloud view only. Controls return when Wi-Fi or Bluetooth reconnects.';

  /// VPS read login for this controller. The local broker login
  /// (`chainsmoker`) and the controller's publish login (`dev_...`) are
  /// different accounts and are refused here.
  static bool isCloudAppReaderUser(String username, String deviceId) {
    final user = username.trim();
    final id = deviceId.trim();
    if (user.isEmpty || id.isEmpty) return false;
    if (user == 'chainsmoker' || user.startsWith('dev_')) return false;
    if (user == 'app_$id') return true;
    return user.startsWith('app_${id}_');
  }

  /// Cloud view: no Wi-Fi, Bluetooth, or VPN cook path, and the phone VPS
  /// reader is connected. A stored reading is enough to open the session
  /// when the app launches on cellular. It stays up when the controller
  /// stops publishing. It ends only when a local path is carrying cook data
  /// again. [holding] is the view already on screen, so a reader reconnect
  /// does not drop it. [lastFreshCloudAt] stays in the signature for callers.
  static bool cloudViewLive({
    required bool cookPathLive,
    required bool cloudReaderUp,
    required DateTime? lastFreshCloudAt,
    bool holding = false,
  }) {
    if (cookPathLive) return false;
    if (holding) return true;
    if (!cloudReaderUp) return false;
    return true;
  }

  /// [latchedBle] is true when BLE was already the control transport.
  static bool useBleForControl(int rssi, {required bool latchedBle}) {
    if (latchedBle) {
      return !rssiTooWeak(rssi);
    }
    return rssiStrongEnough(rssi);
  }

  /// Phone Wi-Fi is already known to be off. Bluetooth is the cook path
  /// as soon as the switch is on and the link is up. A leftover LAN session
  /// and the RSSI latch do not keep Wi-Fi.
  static bool bleTakesPathNow({
    required bool phoneWifiKnownDown,
    required bool useBleForLocal,
    required bool bleConnected,
  }) {
    return phoneWifiKnownDown && useBleForLocal && bleConnected;
  }

  /// Settings name change. Wi-Fi needs the phone, the controller, and a live
  /// link. Bluetooth is allowed when Use BLE for local is on and GATT is up.
  /// Wi-Fi wins when both are ready.
  static bool controllerRenameOverWifi({
    required bool phoneOnWifi,
    required bool controllerOnWifi,
    required bool appControllerLinkUp,
  }) {
    return phoneOnWifi && controllerOnWifi && appControllerLinkUp;
  }

  static bool controllerRenameOverBle({
    required bool phoneOnWifi,
    required bool controllerOnWifi,
    required bool appControllerLinkUp,
    required bool useBleForLocal,
    required bool bleLinkUp,
  }) {
    if (controllerRenameOverWifi(
      phoneOnWifi: phoneOnWifi,
      controllerOnWifi: controllerOnWifi,
      appControllerLinkUp: appControllerLinkUp,
    )) {
      return false;
    }
    return useBleForLocal && bleLinkUp;
  }

  static String? controllerRenameBlock({
    required bool phoneOnWifi,
    required bool controllerOnWifi,
    required bool appControllerLinkUp,
    required bool useBleForLocal,
    required bool bleLinkUp,
  }) {
    if (controllerRenameOverWifi(
          phoneOnWifi: phoneOnWifi,
          controllerOnWifi: controllerOnWifi,
          appControllerLinkUp: appControllerLinkUp,
        ) ||
        controllerRenameOverBle(
          phoneOnWifi: phoneOnWifi,
          controllerOnWifi: controllerOnWifi,
          appControllerLinkUp: appControllerLinkUp,
          useBleForLocal: useBleForLocal,
          bleLinkUp: bleLinkUp,
        )) {
      return null;
    }
    return 'Connect this phone and the controller on Wi-Fi with a live link, '
        'or turn on Use BLE for local while Bluetooth is connected.';
  }

  /// Phone VPS socket is up and the controller is on Wi-Fi, so the portal
  /// label can update during this save. Otherwise the controller sends the
  /// name the next time it connects to the server.
  static bool portalRenameConfirmsNow({
    required bool phonePortalUp,
    required bool controllerOnWifi,
  }) {
    return phonePortalUp && controllerOnWifi;
  }

  static const portalRenameLater =
      'The controller has the new name. The online portal will show it the '
      'next time the controller connects to the server.';

  /// Grill chamber/status should not use portal HTTP when home MQTT or BLE carries live data.
  static bool localGrillStatusPathLive({
    required bool lanCookLive,
    required bool useBleForLocal,
    required bool bleCookLive,
  }) {
    if (lanCookLive) return true;
    if (useBleForLocal && bleCookLive) return true;
    return false;
  }
}

/// Phone Settings switches that pick the cook path.
class CommandPathSettings {
  const CommandPathSettings({
    this.useBleForLocal = true,
    this.remoteVpnCommands = false,
    this.sendCookData = true,
    this.emailVerified = false,
    this.cloudNote = '',
  });

  final bool useBleForLocal;
  final bool remoteVpnCommands;
  final bool sendCookData;
  final bool emailVerified;
  final String cloudNote;

  CommandPathSettings copyWith({
    bool? useBleForLocal,
    bool? remoteVpnCommands,
    bool? sendCookData,
    bool? emailVerified,
    String? cloudNote,
  }) {
    return CommandPathSettings(
      useBleForLocal: useBleForLocal ?? this.useBleForLocal,
      remoteVpnCommands: remoteVpnCommands ?? this.remoteVpnCommands,
      sendCookData: sendCookData ?? this.sendCookData,
      emailVerified: emailVerified ?? this.emailVerified,
      cloudNote: cloudNote ?? this.cloudNote,
    );
  }
}
