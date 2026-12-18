/// Grill BLE pairing trust from status CSV field 15 / CFG STATUS lines.
enum GrillBleTrustState { paired, unpaired, unknown }

class GrillBleTrust {
  const GrillBleTrust._();

  static bool isPairedLine(String statusText) {
    return statusText.contains('BLE: paired');
  }

  static bool isUnpairedLine(String statusText) {
    if (statusText.contains('BLE: unpaired')) return true;
    if (statusText.contains('BLE: needs setup')) return true;
    if (statusText.contains('BLE: pair first')) return true;
    if (statusText.contains('BLE: pair denied')) return true;
    return false;
  }

  /// Controller has no saved Wi-Fi. The phone should start BLE pairing.
  static bool needsFreshWifiPair(String statusText) {
    return statusText.contains('BLE: needs setup');
  }

  /// Factory reset / no Wi-Fi on the grill — not routine `BLE: unpaired` after
  /// provisioning when the GATT session ended but LAN MQTT still works.
  static bool requiresPhoneReprovision(String statusText) {
    if (statusText.contains('BLE: needs setup')) return true;
    if (statusText.contains('BLE: pair first')) return true;
    return false;
  }

  /// Panel / status_msg lines that mean the phone should show BLE setup.
  static bool isPairingReadyLine(String statusText) {
    final t = statusText.trim().toLowerCase();
    if (t.contains('ready for bt pairing')) return true;
    if (t.contains('ble setup')) return true;
    return false;
  }

  static bool liveRequiresPhoneBleSetup(
    Map<String, dynamic> live, {
    required String statusMsg,
  }) {
    if (liveExplicitlyBlePaired(live)) return false;
    if (requiresPhoneReprovision(statusMsg)) return true;
    if (live['ble_pairing_ready'] == true) return true;
    if (isPairingReadyLine(statusMsg)) return true;
    // ble_paired:false after phone CFG APPLY is normal (GATT ended; STA/MQTT up).
    if (live['wifi_sta_up'] == true) return false;
    if (live['ble_paired'] == false) return false;
    return false;
  }

  static bool liveExplicitlyBlePaired(Map<String, dynamic> live) {
    return live['ble_paired'] == true;
  }

  static bool pairingAttentionStatus(String statusText) {
    return isPairingReadyLine(statusText) || isUnpairedLine(statusText);
  }

  /// Classify the controller status line for pairing trust.
  static GrillBleTrustState parse(String statusText) {
    if (isPairedLine(statusText)) return GrillBleTrustState.paired;
    if (isUnpairedLine(statusText)) return GrillBleTrustState.unpaired;
    return GrillBleTrustState.unknown;
  }

  static bool? toNullableBool(GrillBleTrustState state) {
    switch (state) {
      case GrillBleTrustState.paired:
        return true;
      case GrillBleTrustState.unpaired:
        return false;
      case GrillBleTrustState.unknown:
        return null;
    }
  }
}
