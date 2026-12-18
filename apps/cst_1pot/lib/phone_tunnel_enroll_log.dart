import 'app_setup_store.dart';
import 'link_trace.dart';
import 'tailscale_remote_provision.dart';

/// Link log snapshots for in-app phone Tailscale enroll (no secrets in log).
abstract final class PhoneTunnelEnrollLog {
  static String? _lastSnapshotSig;

  static Future<void> snapshot({required String reason}) async {
    final hostname = await AppSetupStore.loadOrCreatePhoneNodeHostname();
    final joined = await AppSetupStore.loadPhoneTunnelJoined();
    final key = await AppSetupStore.loadPhoneTailscaleAuthKey() ?? '';
    final tail = await AppSetupStore.loadTailnetHost();
    // Dedupe on enroll state only: callers with different reasons alternate
    // every second (app tick + ensure) and flooded the Link log.
    final sig =
        'host=$hostname|joined=$joined|key=${key.isNotEmpty}|tail=${tail ?? ""}';
    if (sig == _lastSnapshotSig) return;
    _lastSnapshotSig = sig;

    final keyLine = key.isEmpty
        ? 'phone enroll key: none stored'
        : 'phone enroll key: ${TailscaleRemoteProvision.maskAuthKey(key)} (pending TsnetUp)';
    final tailLine = (tail != null && tail.trim().isNotEmpty)
        ? 'saved grill tailnet: $tail'
        : 'saved grill tailnet: none (need BLE/LAN once for 100.x)';
    LinkTrace.instance.enroll(
      '$reason | node $hostname | joined=$joined | $keyLine | $tailLine',
    );
  }

  static void resetSnapshotDedup() {
    _lastSnapshotSig = null;
  }
}
