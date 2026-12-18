import 'lan_host.dart';
import 'models/device_state.dart';

/// Cook commands are allowed only when the live snapshot names the
/// controller the phone has selected.
class ControllerCommandGate {
  static bool matches(String? activeId, String? liveId) {
    final active = activeId?.trim() ?? '';
    final live = liveId?.trim() ?? '';
    if (active.isEmpty || live.isEmpty) return false;
    return LanHost.deviceIdsMatch(live, active);
  }

  static void requireMatch(String? activeId, String? liveId) {
    if (!matches(activeId, liveId)) {
      throw StateError(
        'This controller does not match the selected controller',
      );
    }
  }

  /// Drop the previous controller's cook fields. Units stay. Setpoint goes
  /// back to the empty default until the next live snapshot.
  static DeviceState clearedForSwitch(DeviceState current) {
    return DeviceState(
      unitsFahrenheit: current.unitsFahrenheit,
      linkLabel: 'Connecting…',
    );
  }
}
