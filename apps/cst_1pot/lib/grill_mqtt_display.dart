import 'app_setup_store.dart';
import 'grill_mqtt.dart';
import 'lan_host.dart';
import 'models/device_state.dart';
import 'tailnet_host.dart';

/// Owner-facing LAN MQTT broker details (same login for Wi-Fi and tailnet).
class GrillMqttDisplayInfo {
  const GrillMqttDisplayInfo({
    required this.grillId,
    this.lanIp,
    this.lanHost,
    this.tailnetHost,
    this.username,
    this.password,
  });

  final String? grillId;
  int get port => GrillMqtt.port;
  final String? lanIp;
  final String? lanHost;
  final String? tailnetHost;
  final String? username;
  final String? password;

  bool get hasCredentials =>
      (username?.isNotEmpty ?? false) && (password?.isNotEmpty ?? false);

  /// Broker targets the owner can paste into another MQTT client.
  List<String> get brokerTargets {
    final out = <String>[];
    void add(String? v) {
      final t = v?.trim() ?? '';
      if (t.isEmpty || out.contains(t)) return;
      out.add(t);
    }
    add(lanIp);
    add(lanHost);
    add(tailnetHost);
    return out;
  }
}

/// Loads stored per-controller LAN MQTT login and known broker addresses (no logging).
Future<GrillMqttDisplayInfo> loadGrillMqttDisplayInfo({
  required String savedHost,
  required String lanHostname,
  required String liveWifiIp,
  required String mqttBrokerHost,
}) async {
  final grillId = LanHost.canonicalUnitHost(
    savedHost: savedHost,
    grillLanHostname: lanHostname.isNotEmpty ? lanHostname : savedHost,
  );
  final creds = grillId != null
      ? await AppSetupStore.loadLocalMqttCreds(grillId)
      : await AppSetupStore.loadAnyLocalMqttCreds();

  String? lanIp;
  for (final raw in [
    liveWifiIp,
    await AppSetupStore.loadLastLanIp(),
    await AppSetupStore.loadManualLanIp(),
  ]) {
    final t = raw?.trim() ?? '';
    if (LanHost.isIpv4(t) && !TailnetHost.isTailnetIpv4(t)) {
      lanIp = t;
      break;
    }
  }

  var lanHost = lanHostname.trim();
  if (lanHost.isEmpty) lanHost = savedHost.trim();
  if (lanHost.isEmpty) lanHost = grillId ?? '';

  String? tail = (await AppSetupStore.loadTailnetHost())?.trim();
  if (tail != null && tail.isEmpty) tail = null;
  final bound = mqttBrokerHost.trim();
  if (TailnetHost.isTailnetIpv4(bound)) {
    tail = bound;
  }

  return GrillMqttDisplayInfo(
    grillId: grillId,
    lanIp: lanIp,
    lanHost: lanHost.isEmpty ? null : lanHost,
    tailnetHost: tail,
    username: creds?.user,
    password: creds?.pass,
  );
}

/// Convenience when [DeviceState] and link host are already available.
Future<GrillMqttDisplayInfo> loadGrillMqttDisplayForState({
  required String linkHost,
  required DeviceState state,
}) {
  return loadGrillMqttDisplayInfo(
    savedHost: linkHost,
    lanHostname: state.lanHostname,
    liveWifiIp: state.wifiIp,
    mqttBrokerHost: state.mqttBrokerHost,
  );
}
