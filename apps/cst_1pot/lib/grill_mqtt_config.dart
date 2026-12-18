/// Build-time toggles for on-controller LAN MQTT (not the VPS portal broker).
abstract final class GrillMqttConfig {
  /// On-grill LAN broker login: `chainsmoker` / `smokestuff` (MQTT 3.1.1, port 1883).
  static const useDefaultLanLogin = bool.fromEnvironment(
    'CST1POT_DEFAULT_LAN_MQTT_LOGIN',
    defaultValue: true,
  );
}
