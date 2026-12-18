/// Tailscale CGNAT range (direct tailnet peers).
abstract final class TailnetHost {
  static final RegExp _tailnetV4 = RegExp(
    r'^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.\d{1,3}\.\d{1,3}$',
  );

  static bool isTailnetIpv4(String? raw) {
    if (raw == null) return false;
    final t = raw.trim();
    if (t.isEmpty) return false;
    return _tailnetV4.hasMatch(t);
  }

  static String? normalizeTailnetIp(String? raw) {
    if (raw == null) return null;
    final t = raw.trim();
    if (!isTailnetIpv4(t)) return null;
    return t;
  }

  /// Leave the home broker for the tailnet address.
  /// Wi-Fi down, or the LAN broker has stopped sending live data.
  static bool shouldMoveToVpn({
    required bool phoneHasWifi,
    required bool mqttLive,
    required String boundBroker,
    required bool lanBrokerSilent,
  }) {
    if (mqttLive && isTailnetIpv4(boundBroker)) return false;
    if (!phoneHasWifi) return true;
    // Home Wi-Fi with no LAN MQTT (BLE-only cook, or still connecting): do not
    // tear down toward VPN; LAN probe / saved broker handles cook on Wi-Fi.
    if (!mqttLive) return false;
    if (lanBrokerSilent && !isTailnetIpv4(boundBroker)) return true;
    return false;
  }

  /// True when [rows] include a Wi-Fi interface with a normal IPv4.
  /// `en0` is the phone Wi-Fi. Cellular (`pdp_ip`) and Tailscale (`utun`) are not.
  static bool rowsHaveWifiIpv4(Iterable<({String iface, String address})> rows) {
    for (final row in rows) {
      final name = row.iface.toLowerCase();
      if (name != 'en0' && !name.startsWith('en')) continue;
      final address = row.address.trim();
      if (address.isEmpty || address.startsWith('127.')) continue;
      if (address.startsWith('169.254.')) continue;
      if (isTailnetIpv4(address)) continue;
      return true;
    }
    return false;
  }
}
