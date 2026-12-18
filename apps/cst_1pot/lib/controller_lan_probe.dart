import 'dart:io';

import 'grill_mqtt.dart';
import 'lan_host.dart';

/// TCP reachability for the phone's home-LAN cook path (not cloud MQTT).
abstract final class ControllerLanProbe {
  static String? _liveBrokerIp;

  /// The cook MQTT session is already on this broker. Reachability checks
  /// must not open a second TCP socket to port 1883.
  static void noteSession(String? ip) {
    final trimmed = ip?.trim() ?? '';
    _liveBrokerIp = LanHost.isIpv4(trimmed) ? trimmed : null;
  }

  static bool sessionOwns(String ip) {
    final live = _liveBrokerIp;
    return live != null && live == ip.trim();
  }

  static Future<bool> tcpReachable(
    String ip, {
    bool splitUnit = false,
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    if (!LanHost.isIpv4(ip)) return false;
    if (sessionOwns(ip)) return true;
    if (splitUnit && ip.isEmpty) return false;
    final port = GrillMqtt.port;
    try {
      final sock = await Socket.connect(ip, port, timeout: timeout);
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool profileIsSplitUnit({String? deviceId, String? lanHost}) {
    return LanHost.isSplitRadioId(deviceId) || LanHost.isSplitRadioId(lanHost);
  }
}
