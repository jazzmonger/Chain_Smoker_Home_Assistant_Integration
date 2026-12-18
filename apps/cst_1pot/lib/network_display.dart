import 'lan_host.dart';

/// Settings copy for controller Wi-Fi / host (MQTT path may omit HTTP entity reads).
abstract final class NetworkDisplay {
  static String wifiSummary({
    required String wifiSsid,
    required bool? grillWifiStaUp,
    required bool mqttLive,
    required bool connected,
    String wifiIp = '',
  }) {
    if (grillWifiStaUp == false) return 'Not linked';
    final ssid = wifiSsid.trim();
    final ip = wifiIp.trim();
    if (ssid.isNotEmpty && ip.isNotEmpty) return '$ssid · $ip';
    if (ssid.isNotEmpty) return ssid;
    if (ip.isNotEmpty) return ip;
    if (mqttLive && connected) return 'Connected';
    return 'Not linked';
  }

  static String smokerHost({
    required String lanHostname,
    required String savedLanHost,
    required String connectedIpv4,
    required String linkHost,
  }) {
    var name = lanHostname.trim();
    if (name.isEmpty) name = savedLanHost.trim();
    if (name.isNotEmpty && LanHost.isIpv4(name)) name = '';
    final ip = connectedIpv4.trim();
    if (name.isNotEmpty && ip.isNotEmpty && name != ip) {
      return '$name ($ip)';
    }
    if (name.isNotEmpty) return name;
    if (ip.isNotEmpty) return ip;
    final h = linkHost.trim();
    return h.isEmpty ? 'Not set' : h;
  }

  static String wifiDetailHost({
    required String lanHostname,
    required String savedLanHost,
    required String linkHost,
  }) {
    var name = lanHostname.trim();
    if (name.isEmpty) name = savedLanHost.trim();
    if (name.isNotEmpty && !LanHost.isIpv4(name)) return name;
    if (linkHost.isNotEmpty && !LanHost.isIpv4(linkHost)) return linkHost;
    return '--';
  }
}
