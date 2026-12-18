/// Throttle consumer-portal REST calls from the phone.
abstract final class PortalHttpPolicy {
  /// ThermoWorks / account catalog / whoami — not cook telemetry (that is MQTT).
  static const minInterval = Duration(seconds: 60);

  static bool due(DateTime? last, {bool force = false}) {
    if (force) return true;
    if (last == null) return true;
    return DateTime.now().difference(last) >= minInterval;
  }
}
