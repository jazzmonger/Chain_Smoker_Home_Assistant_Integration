import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'grill_mqtt.dart';
import 'models/esphome_entities.dart';

/// Cloud temps send the firepot as Celsius in `tc_c`, not `firepot_f`.
///
/// `true` / `false` when this payload says the sensor is on or off.
/// `null` when this payload does not mention the firepot.
bool? portalFirepotSensor(Map<String, dynamic> data) {
  final flag = data['firepot_tc'];
  if (flag is bool) return flag;
  if (!data.containsKey('tc_c') && !data.containsKey('firepot_f')) return null;
  return portalFirepotF(data) != null;
}

double? portalFirepotF(Map<String, dynamic> data) {
  final direct = data['firepot_f'];
  if (direct is num) {
    final f = direct.toDouble();
    if (!f.isNaN && f >= 0) return f;
  }
  final tc = data['tc_c'];
  if (tc is List && tc.isNotEmpty && tc.first is num) {
    final c = (tc.first as num).toDouble();
    if (!c.isNaN) {
      final f = c * 9.0 / 5.0 + 32.0;
      if (f >= 0) return f;
    }
  }
  return null;
}

void applyPortalCookMode(Map<String, dynamic> next, Map<String, dynamic> data) {
  final explicitGo = data['go'];
  if (explicitGo is bool) next['go'] = explicitGo;
  final explicitCook = data['cook_mode'];
  final namedCook = explicitCook is String ? explicitCook.trim() : '';
  if (namedCook.isNotEmpty) next['cook_mode'] = namedCook;
  final mode = data['mode'];
  if (mode is! String) return;
  switch (mode) {
    case 'hold':
      if (explicitGo is! bool) next['go'] = true;
      if (namedCook.isEmpty) next['cook_mode'] = 'Heat';
    case 'smoke_all':
      if (explicitGo is! bool) next['go'] = true;
      if (namedCook.isEmpty) next['cook_mode'] = 'Smoke';
    case 'off':
      if (explicitGo is! bool) next['go'] = false;
  }
}

/// Read-only live feed from the portal MQTT debug WebSocket (browser session cookie).
class PortalMqttDebugClient {
  PortalMqttDebugClient({required this.onLive});

  final void Function(Map<String, dynamic> live) onLive;

  WebSocketChannel? _channel;
  StreamSubscription? _sub;
  Map<String, dynamic>? _live;
  var _connected = false;

  bool get isConnected => _connected;

  Future<void> connect(Uri wsUrl, {required String deviceId}) async {
    await close();
    final channel = WebSocketChannel.connect(wsUrl);
    _channel = channel;
    channel.sink.add(jsonEncode({'type': 'filter', 'device_id': deviceId}));
    _sub = channel.stream.listen(
      (raw) => _onFrame(raw, deviceId),
      onError: (_) {
        _connected = false;
      },
      onDone: () {
        _connected = false;
      },
    );
    _connected = true;
  }

  void _onFrame(Object? raw, String deviceId) {
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(raw as String);
      if (decoded is Map) {
        data = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      return;
    }
    if (data == null) return;
    final type = data['type'];
    if (type == 'hello' || type == 'mqtt_status') {
      return;
    }
    if (type != 'message') return;
    final topic = (data['topic'] as String?) ?? '';
    final payload = (data['payload'] as String?) ?? '';
    if (topic.isEmpty) return;
    final prefix = 'smoker/$deviceId/';
    if (!topic.toLowerCase().startsWith(prefix.toLowerCase())) return;

    _live = GrillMqtt.foldPublish(_live, topic, payload);
    _mergeStructuredTelemetry(topic, payload);
    final snap = _live;
    if (snap != null && snap.isNotEmpty) {
      onLive(Map<String, dynamic>.from(snap));
    }
  }

  void _mergeStructuredTelemetry(String topic, String payload) {
    if (!payload.trim().startsWith('{')) return;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return;
      final data = Map<String, dynamic>.from(decoded);
      final next = <String, dynamic>{...?_live};
      if (topic.endsWith('/telemetry/temp') && data['kind'] == 'temps') {
        if (data['pit_f'] != null) next['pit_f'] = data['pit_f'];
      }
      final sensor = portalFirepotSensor(data);
      if (sensor != null) {
        next['firepot_tc'] = sensor;
        if (sensor) {
          final firepot = portalFirepotF(data);
          if (firepot != null) next['firepot_f'] = firepot;
        } else {
          next.remove('firepot_f');
        }
      }
      next['wifi_sta_up'] = true;
      final net = data['net'];
      if (net is Map) {
        final ip = net['local_ip'];
        if (ip is String && ip.trim().isNotEmpty) next['wifi_ip'] = ip.trim();
      }
      if (topic.endsWith('/telemetry/setpoint') && data['kind'] == 'setpoint') {
        if (data['setpoint_f'] != null) next['setpoint_f'] = data['setpoint_f'];
      }
      if (data['auger_on'] is bool) next['auger_on'] = data['auger_on'];
      if (data['hotrod_on'] is bool) next['hotrod_on'] = data['hotrod_on'];
      if (data['fan_on'] is bool) next['fan_on'] = data['fan_on'];
      if (data['fans'] is bool) next['fan_on'] = data['fans'];
      if (data['lighting'] is bool) next['hotrod_on'] = data['lighting'];
      if (data['status_msg'] is String) next['status_msg'] = data['status_msg'];
      final name = data['smoker_display_name'];
      if (name is String && name.trim().isNotEmpty) {
        next['smoker_display_name'] = name.trim();
      }
      final idx = data['p_index'];
      if (idx is num) {
        final i = idx.round();
        if (i >= 0 && i < Cs1PotEntities.pLevels.length) {
          next['p_level'] = Cs1PotEntities.pLevels[i];
        }
      }
      applyPortalCookMode(next, data);
      if (topic.endsWith('/telemetry/meta') && data['kind'] == 'meta') {
        final fw = data['fw'];
        if (fw is Map && fw['s3'] != null) {
          next['fw_s3'] = fw['s3'];
        }
        if (data['recipe'] is! Map) next['recipe'] = null;
      }
      _live = next;
    } catch (_) {}
  }

  Future<void> close() async {
    _connected = false;
    await _sub?.cancel();
    _sub = null;
    await _channel?.sink.close();
    _channel = null;
    _live = null;
  }
}
