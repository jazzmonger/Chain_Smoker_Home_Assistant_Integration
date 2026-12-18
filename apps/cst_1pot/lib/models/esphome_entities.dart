/// ESPHome entity names on `chain-smoker-1pot` (must match YAML `name:` fields).
abstract final class Cs1PotEntities {
  static const switchGo = 'Smoker Power';
  static const selectCookMode = 'Cook Mode';
  static const selectP = 'P Select';
  static const numberSetpoint = 'Smoker Set Temperature';

  /// ESPHome `web_server` object_id for [numberSetpoint].
  static const slugSetpoint = 'smoker_set_temperature';
  static const sensorChamber = 'Chamber Temperature';
  static const sensorFirepot = 'FirePot Temperature';
  static const sensorPellet = 'Pellet Level';
  static const sensorPelletDistanceMm = 'Pellet Distance Mm';
  static const switchPelletTof = 'Pellet ToF Sensor';
  static const textStatus = 'Status Message';

  static const textWifiIp = 'WiFi IP Address';
  static const textWifiSsid = 'WiFi SSID';
  static const textLanHostname = 'LAN Hostname';
  static const textFirmware = 'Firmware Version';
  static const textTailnetIp = 'Tailscale Tailnet IP';

  static const switchUnitsF = 'Settings Units Fahrenheit';
  static const switchThemeDark = 'Settings Theme Dark';
  static const numberBrightness = 'Settings Brightness';
  static const numberRelightF = 'Settings Relight F';
  static const numberChamberCalOffsetF = 'Settings Chamber Cal Offset F';
  static const numberPelletWarn = 'Settings Pellet Warn Pct';
  static const numberPelletCalEmpty = 'Settings Pellet Cal Empty Mm';
  static const numberPelletCalFull = 'Settings Pellet Cal Full Mm';
  static const switchChildproofLock = 'Settings Childproof Lock';
  static const numberChildproofPin = 'Settings Childproof Pin';
  static const buttonFactoryReset = 'Settings Factory Reset';
  static const buttonPhoneCookHeat = 'Phone Cook Heat';
  static const buttonPhoneCookSmoke = 'Phone Cook Smoke';
  static const buttonPhoneSetpointUp = 'Phone Setpoint Up';
  static const buttonPhoneSetpointDown = 'Phone Setpoint Down';
  static const slugPhoneSetpointUp = 'phone_setpoint_up';
  static const slugPhoneSetpointDown = 'phone_setpoint_down';

  static const cookModes = ['Heat', 'Smoke'];
  static const pLevels = ['P0', 'P1', 'P2', 'P3', 'P4', 'Adaptive'];

  /// Main-cook pills 1-5 map to P0-P4 (pill 5 is P4). Adaptive has no pill.
  static int? smokePillForPLevel(String p) {
    switch (p) {
      case 'P0':
        return 1;
      case 'P1':
        return 2;
      case 'P2':
        return 3;
      case 'P3':
        return 4;
      case 'P4':
        return 5;
      default:
        return null;
    }
  }

  static String pLevelForSmokePill(int pill) {
    if (pill <= 1) return 'P0';
    if (pill >= 5) return 'P4';
    return 'P${pill - 1}';
  }

  static const switchManualAuger = 'Manual Auger';
  static const switchManualHotrod = 'Manual Hotrod';
  static const switchAugerGpio = '-Auger';
  static const switchHotrodGpio = '-HotRod';
  static const binaryPrimeActive = 'Prime Active';
  static const binaryManualAugerHold = 'Manual Auger Hold';
  static const binaryManualHotrodHold = 'Manual Hotrod Hold';
  static const binaryAugerOutput = 'Auger Output';
  static const binaryHotrodOutput = 'Hotrod Output';
  static const buttonManualPrime90 = 'Manual Prime 90';
  static const buttonManualPrime180 = 'Manual Prime 180';
  static const buttonManualPrime350 = 'Manual Prime 350';
  static const buttonManualPrimeCancel = 'Manual Prime Cancel';
  static const buttonPhoneLanLink = 'Phone LAN Link';
  static const numberPhoneLanHeartbeat = 'Phone LAN Heartbeat';

  /// ESPHome `web_server` REST paths use `object_id`, not display `name`.
  static const slugPhoneLanLink = 'phone_lan_link';
  static const slugPhoneLanHeartbeat = 'phone_lan_heartbeat';
  static const binaryCloudMqttLinked = 'Cloud MQTT Linked';
  static const binaryHaApiLinked = 'Home Assistant API Linked';
  static const binaryBleClientLinked = 'BLE Client Linked';
  static const binaryPhoneLanLinked = 'Phone LAN Linked';

  /// Set only after BLE setup (per-unit `chainsmoker1pot-XXXX.local`).
  static const defaultHost = '';
}
