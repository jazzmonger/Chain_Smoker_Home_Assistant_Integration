/// 2CPU split-MCU: the radio owns Wi-Fi. The phone uses LAN MQTT.
abstract final class TwoCpuTransport {
  static const bonjourSplitMcuKey = 'split_mcu';

  static bool bonjourReportsSplitMcu(Map<String, String> txt) {
    final v = txt[bonjourSplitMcuKey]?.trim().toLowerCase();
    return v == '1' || v == 'true' || v == 'yes';
  }

  /// User-visible offline semantics (PDF section 11).
  static String linkStatusLabel({
    required bool c5Reachable,
    required bool uartLinkUp,
  }) {
    if (!c5Reachable) return 'Controller offline';
    if (!uartLinkUp) return 'Controller online — cook link degraded';
    return 'Controller online';
  }
}
