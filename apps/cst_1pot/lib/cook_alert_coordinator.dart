import 'cook_alert.dart';
import 'phone_alerts.dart';

typedef CookAlertDeliver = void Function(CookAlert alert);
typedef CookAlertControllerAck = void Function(String eventId);

/// One-shot delivery for a controller alert id across MQTT, BLE, and schedules.
class CookAlertCoordinator {
  CookAlertCoordinator({
    CookAlertDeliver? deliver,
    CookAlertControllerAck? onControllerEvent,
  })  : _deliver = deliver ?? _defaultDeliver,
        _onController = onControllerEvent ?? _defaultAck;

  final CookAlertDeliver _deliver;
  final CookAlertControllerAck _onController;

  String? _lastKey;

  static void _defaultDeliver(CookAlert alert) {
    PhoneAlerts.instance.ingestControllerEvent(alert.id);
    PhoneAlerts.instance.show(alert);
  }

  static void _defaultAck(String id) {
    PhoneAlerts.instance.ingestControllerEvent(id);
  }

  /// Live telemetry can repeat the same alert for minutes; only act on a change.
  bool ingestLive(Map<String, dynamic> live, String originLabel) {
    final alert = CookAlert.fromLive(live['alert']);
    if (alert == null) return false;
    return present(_withSource(alert, originLabel));
  }

  /// Retained cst/alert or BLE ALERT line.
  bool ingestTransport(CookAlert alert, String originLabel) {
    return present(_withSource(alert, originLabel));
  }

  bool present(CookAlert alert) {
    final key = alert.deliveryKey.trim();
    if (key.isEmpty) return false;
    if (_lastKey == key) return false;
    _lastKey = key;
    _onController(alert.id);
    _deliver(alert);
    return true;
  }

  void reset() {
    _lastKey = null;
  }

  static CookAlert _withSource(CookAlert alert, String source) {
    if (alert.source.isNotEmpty) return alert;
    return CookAlert(
      id: alert.id,
      kind: alert.kind,
      message: alert.message,
      source: source,
    );
  }
}