import 'ha_websocket_client.dart';

/// Home Assistant alert prefs and notify entity list for the embedded panel.
class HaAlertsSettingsApi {
  HaAlertsSettingsApi(this._ws);

  final HaWebsocketClient _ws;

  Future<List<HaNotifyTarget>> listNotifyTargets() async {
    if (!_ws.isOpen) await _ws.connect();
    final resp = await _ws.sendCommand('chain_smoker/alert_targets');
    final raw = (resp['result']?['targets'] as List?) ?? [];
    return [
      for (final row in raw)
        if (row is Map)
          HaNotifyTarget(
            entityId: row['entity_id']?.toString() ?? '',
            name: row['name']?.toString() ?? '',
          ),
    ].where((t) => t.entityId.isNotEmpty).toList();
  }

  Future<HaNotifySettings> loadSettings(String entryId) async {
    if (!_ws.isOpen) await _ws.connect();
    final resp = await _ws.sendCommand(
      'chain_smoker/notify_settings/get',
      extra: {'entry_id': entryId},
    );
    final body = resp['result']?['settings'];
    if (body is! Map) return HaNotifySettings.empty;
    return HaNotifySettings.fromJson(body);
  }

  Future<void> saveSettings(String entryId, HaNotifySettings settings) async {
    await _ws.sendCommand(
      'chain_smoker/notify_settings/set',
      extra: {'entry_id': entryId, 'settings': settings.toJson()},
    );
  }

  Future<void> ackAlert({required String entryId, required String alertId}) async {
    await _ws.sendCommand(
      'chain_smoker/alert/ack',
      extra: {'entry_id': entryId, 'alert_id': alertId},
    );
  }
}

class HaNotifyTarget {
  const HaNotifyTarget({required this.entityId, required this.name});

  final String entityId;
  final String name;
}

class HaNotifySettings {
  const HaNotifySettings({
    required this.enabled,
    required this.recipe,
    required this.fireOut,
    required this.temperature,
    required this.pellet,
    required this.notifyTarget,
  });

  final bool enabled;
  final bool recipe;
  final bool fireOut;
  final bool temperature;
  final bool pellet;
  final String notifyTarget;

  static const empty = HaNotifySettings(
    enabled: true,
    recipe: true,
    fireOut: true,
    temperature: true,
    pellet: true,
    notifyTarget: '',
  );

  factory HaNotifySettings.fromJson(Map body) {
    return HaNotifySettings(
      enabled: body['enabled'] == true,
      recipe: body['recipe'] != false,
      fireOut: body['fire_out'] != false,
      temperature: body['temperature'] != false,
      pellet: body['pellet'] != false,
      notifyTarget: body['notify_target']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'recipe': recipe,
        'fire_out': fireOut,
        'temperature': temperature,
        'pellet': pellet,
        'notify_target': notifyTarget,
      };
}