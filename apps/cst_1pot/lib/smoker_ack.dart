/// Controller is setting-of-record; app commands must be acknowledged by the controller.
abstract final class SmokerAck {
  /// Time to poll the grill after a phone command before giving up.
  static const settleWindow = Duration(seconds: 8);

  /// Split LAN MQTT: status cadence is about 1 s; do not block the UI longer.
  static const splitWsSettleWindow = Duration(seconds: 3);

  static const pollInterval = Duration(milliseconds: 350);

  /// Phone Heat/Smoke/Off stays painted this long. A missing ack reverts at once.
  static const modeStick = Duration(seconds: 2);

  /// BLE GATT: status notify usually arrives within a few hundred ms.
  static const bleSettleWindow = Duration(seconds: 2);

  static const blePollInterval = Duration(milliseconds: 100);
}
