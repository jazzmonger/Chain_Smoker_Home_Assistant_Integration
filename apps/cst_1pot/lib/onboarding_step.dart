/// Onboarding / pairing steps — see repo `docs/PAIRING_GUIDE.md` (build contract section).
enum OnboardingStep {
  permissions,
  bleDiscover,
  blePair,
  smokerName,
  cellPhone,
  portalAccount,
  wifiScan,
  wifiProvision,
  verifyLan,
  done,
}

/// Route results from onboarding child screens.
enum StepResult {
  ok,
  skippedDemo,
  retry,
  back,
}

/// Frozen BLE/panel step strings (2CPU). Must match firmware `strcmp` targets.
abstract final class PanelSetupStep {
  static const waitingForName = 'Waiting for a name';
  static const onlineAccount = 'Online account';
  static const onlineAccessSaved = 'Online access saved';
  static const discoveringWifiNetworks = 'Discovering Wifi Networks';
  static const chooseWifiOnPhone = 'Choose Wifi Network on phone';
  static const connectingToWifi = 'connecting to Wi-Fi';
  static const wifiJoined = 'Wi-Fi joined';
  static const ready = 'Ready';
}
