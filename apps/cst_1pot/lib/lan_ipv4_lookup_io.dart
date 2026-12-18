import 'dart:io';

import 'lan_host.dart';

/// Cook path is LAN MQTT on the radio.
const int kMqttCookPort = 1883;

/// System resolver for a controller `.local` name. Android has no iOS Bonjour channel.
Future<String?> lookupLanIpv4(String host) async {
  var name = host.trim();
  if (name.isEmpty) return null;
  if (!name.toLowerCase().endsWith('.local')) {
    name = '$name.local';
  }
  try {
    final addrs = await InternetAddress.lookup(
      name,
      type: InternetAddressType.IPv4,
    ).timeout(const Duration(seconds: 4));
    for (final addr in addrs) {
      final ip = addr.address.trim();
      if (LanHost.isIpv4(ip) && !ip.startsWith('127.')) return ip;
    }
  } catch (_) {}
  return null;
}

Future<String?> _lookupQuick(String host) async {
  var name = host.trim();
  if (name.isEmpty) return null;
  if (!name.toLowerCase().endsWith('.local') && !LanHost.isIpv4(name)) {
    name = '$name.local';
  }
  try {
    final addrs = await InternetAddress.lookup(
      name,
      type: InternetAddressType.IPv4,
    ).timeout(const Duration(milliseconds: 1200));
    for (final addr in addrs) {
      final ip = addr.address.trim();
      if (LanHost.isIpv4(ip) && !ip.startsWith('127.')) return ip;
    }
  } catch (_) {}
  return null;
}

/// True when the controller accepts a cook connection on this LAN.
Future<bool> controllerCookPortOpen(String host, {required bool split}) async {
  final port = split ? kMqttCookPort : kMqttCookPort;
  final name = host.trim();
  if (name.isEmpty) return false;
  final targets = <String>[];
  final ip = await _lookupQuick(name);
  if (ip != null) targets.add(ip);
  if (LanHost.isIpv4(name)) {
    targets.add(name);
  } else {
    targets.add(name.toLowerCase().endsWith('.local') ? name : '$name.local');
  }
  final seen = <String>{};
  for (final target in targets) {
    if (!seen.add(target)) continue;
    try {
      final socket = await Socket.connect(
        target,
        port,
        timeout: const Duration(milliseconds: 1200),
      );
      await socket.close();
      return true;
    } catch (_) {}
  }
  return false;
}
