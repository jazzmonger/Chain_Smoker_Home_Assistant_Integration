import 'app_setup_store.dart';
import 'link_trace.dart';
import 'phone_tunnel_enroll_log.dart';
import 'tailscale_platform.dart';
import 'tailscale_remote_provision.dart';

/// Brings up the in-app tailnet node and opens cook TCP through it.
abstract final class PhoneTunnel {
  /// Last line of each kind. Home checks call these every couple of seconds.
  static String? _loggedEnsure;
  static String? _loggedBridge;
  static bool _reportedUp = false;
  static String _lastUpSignature = '';
  static bool _enrollBlocked = false;

  static Future<PhoneTunnelResult>? _ensureInFlight;
  static Future<int?>? _bridgeInFlight;

  static bool _isAuthEnrollFailure(String message) {
    final m = message.toLowerCase();
    // Confirmed auth failures only. A bare "backend:" error (network, timeout)
    // must not wipe the node identity.
    return m.contains('invalid key') ||
        m.contains('authkey') ||
        m.contains('auth key') ||
        m.contains('unauthorized') ||
        (m.contains('backend:') && (m.contains('key') || m.contains('expired')));
  }

  static void _logChanged(String message, String kind) {
    final previous = kind == 'bridge' ? _loggedBridge : _loggedEnsure;
    if (message == previous) return;
    if (kind == 'bridge') {
      _loggedBridge = message;
    } else {
      _loggedEnsure = message;
    }
    LinkTrace.instance.vpn(message);
  }

  /// Wipe enroll failure latch (Remote access reset).
  static void clearEnrollBlock() {
    _enrollBlocked = false;
    _reportedUp = false;
    _lastUpSignature = '';
    _loggedEnsure = null;
    _loggedBridge = null;
    PhoneTunnelEnrollLog.resetSnapshotDedup();
  }

  static Future<void> logEnrollSnapshot({required String reason}) =>
      PhoneTunnelEnrollLog.snapshot(reason: reason);

  /// Join or resume this phone's node. Safe to call on home Wi-Fi.
  ///
  /// Concurrent callers share one in-flight native `TsnetUp` (iOS must not overlap).
  ///
  /// [resetIdentity] drops a previous node so a new 60-second household key is used.
  /// Join with one retry after timeout (aborts stuck native `TsnetUp`).
  static Future<PhoneTunnelResult> ensureResilient({
    bool resetIdentity = false,
    bool retryOnce = true,
  }) async {
    var result = await ensure(resetIdentity: resetIdentity);
    if (result.up || !retryOnce) return result;
    final retry = result.message.contains('timed out') ||
        result.message.contains('phone tunnel failed');
    if (!retry) return result;
    LinkTrace.instance.enroll('phone VPN retry after: ${result.message}');
    // Never wipe on a timeout/generic error. The first attempt already did any
    // requested reset; the retry resumes the same disk identity (and the kept key).
    await TailscalePlatform.abortPhoneTunnel(wipeDisk: false);
    result = await ensure();
    return result;
  }

  static Future<PhoneTunnelResult> ensure({bool resetIdentity = false}) async {
    if (resetIdentity && _ensureInFlight != null) {
      await _ensureInFlight;
    }
    final existing = _ensureInFlight;
    if (existing != null && !resetIdentity) {
      return existing;
    }
    final job = _runEnsure(resetIdentity: resetIdentity);
    _ensureInFlight = job;
    try {
      return await job;
    } finally {
      if (identical(_ensureInFlight, job)) {
        _ensureInFlight = null;
      }
    }
  }

  static Future<PhoneTunnelResult> _runEnsure({required bool resetIdentity}) async {
    if (resetIdentity) {
      await AppSetupStore.savePhoneTunnelJoined(false);
      _reportedUp = false;
      _lastUpSignature = '';
      _enrollBlocked = false;
    }
    await PhoneTunnelEnrollLog.snapshot(
      reason: resetIdentity ? 'phone VPN join (new key)' : 'phone VPN join',
    );
    if (_enrollBlocked && !resetIdentity) {
      LinkTrace.instance.enroll(
        'phone VPN blocked: prior auth key failed — Remote access: Reset phone VPN, paste new tskey-auth-...',
      );
      return const PhoneTunnelResult(
        up: false,
        message: 'phone tunnel needs a new enroll key (Remote access)',
      );
    }
    final hostname = await AppSetupStore.loadOrCreatePhoneNodeHostname();
    final key = await AppSetupStore.loadPhoneTailscaleAuthKey() ?? '';
    final joined = await AppSetupStore.loadPhoneTunnelJoined();
    if (key.isEmpty && !joined) {
      _reportedUp = false;
      LinkTrace.instance.enroll(
        'phone VPN cannot start: no enroll key and node never joined — '
        'paste a one-time phone key in Remote access (Tailscale app alone is OK for MQTT; '
        'in-app phone VPN needs enroll once on Wi-Fi)',
      );
      return const PhoneTunnelResult(
        up: false,
        message: 'phone tunnel has no enroll ticket',
      );
    }
    final quietRefresh = joined && !resetIdentity && key.isEmpty;
    if (quietRefresh && !_reportedUp) {
      LinkTrace.instance.enroll(
        'phone VPN resume: disk identity $hostname (no key — TsnetUp from saved node)',
      );
    } else if (quietRefresh) {
      // Health check of a running node: native reuses it (no TsnetUp).
    } else if (key.isNotEmpty) {
      LinkTrace.instance.enroll(
        'phone VPN TsnetUp: $hostname with key ${TailscaleRemoteProvision.maskAuthKey(key)}',
      );
      _logChanged('tunnel starting $hostname', 'ensure');
    } else {
      _logChanged('tunnel starting $hostname', 'ensure');
    }
    final result = await TailscalePlatform.ensureNode(
      hostname: hostname,
      authKey: key,
      resetIdentity: resetIdentity,
    );
    if (result.up && key.isNotEmpty) {
      await AppSetupStore.clearPhoneTailscaleAuthKey();
      _enrollBlocked = false;
      LinkTrace.instance.enroll(
        'phone VPN enroll ok: one-time key consumed, node $hostname on tailnet',
      );
      PhoneTunnelEnrollLog.resetSnapshotDedup();
    }
    if (result.up) {
      await AppSetupStore.savePhoneTunnelJoined(true);
      final ips = result.ips.isEmpty ? '' : ' ${result.ips}';
      final sig = '$hostname|$ips';
      if (!_reportedUp || sig != _lastUpSignature) {
        LinkTrace.instance.enroll(
          'phone VPN up$ips${ips.isEmpty ? " (no 100.x yet)" : ""}',
        );
        _logChanged('tunnel up$ips', 'ensure');
        _lastUpSignature = sig;
        _reportedUp = true;
      }
    } else {
      _reportedUp = false;
      final detail = result.message.isEmpty ? 'failed' : result.message;
      if (_isAuthEnrollFailure(detail)) {
        if (key.isNotEmpty) {
          await AppSetupStore.clearPhoneTailscaleAuthKey();
        }
        await AppSetupStore.savePhoneTunnelJoined(false);
        await TailscalePlatform.abortPhoneTunnel(wipeDisk: true);
        _enrollBlocked = true;
        LinkTrace.instance.enroll(
          'phone VPN auth failed: $detail — enroll key cleared',
        );
        _logChanged(
          'tunnel $hostname $detail — enroll ticket cleared; '
          'Remote access: Reset phone VPN, then paste a new one-time phone key',
          'ensure',
        );
        PhoneTunnelEnrollLog.resetSnapshotDedup();
      } else {
        // Timeout / generic error: keep the pending key and disk identity so the
        // next ensure resumes the same node instead of registering a new one.
        LinkTrace.instance.enroll(
          key.isNotEmpty
              ? 'phone VPN failed: $detail — key and node identity kept for retry'
              : 'phone VPN failed: $detail — node identity kept',
        );
        _logChanged('tunnel $hostname $detail', 'ensure');
        PhoneTunnelEnrollLog.resetSnapshotDedup();
      }
    }
    return result;
  }

  /// True when we can call [ensure] without spamming "no enroll ticket".
  static Future<bool> hasEnrollMaterial() async {
    if (_enrollBlocked) return false;
    final key = await AppSetupStore.loadPhoneTailscaleAuthKey();
    if (key != null && key.isNotEmpty) return true;
    return AppSetupStore.loadPhoneTunnelJoined();
  }

  /// Loopback port for MQTT to the grill's tailnet address.
  static Future<int?> bridgeTo(String host, {int port = 1883}) async {
    final existing = _bridgeInFlight;
    if (existing != null) {
      return existing;
    }
    final job = _bridgeToOnce(host, port);
    _bridgeInFlight = job;
    try {
      return await job;
    } finally {
      if (identical(_bridgeInFlight, job)) {
        _bridgeInFlight = null;
      }
    }
  }

  static Future<int?> _bridgeToOnce(String host, int port) async {
    final opened = await TailscalePlatform.openBridge(host: host, port: port);
    if (opened.port != null) {
      _logChanged('tunnel bridge 127.0.0.1:${opened.port} -> $host:$port', 'bridge');
      if (opened.relay) {
        _logChanged('grill peer via DERP relay (no direct path yet; one TCP dial per MQTT connect)', 'bridge');
      }
      return opened.port;
    }
    final err = opened.error;
    if (err.contains('timed out')) {
      _logChanged(
        'tunnel bridge $host:$port $err (native dial may still be warming; '
        'MQTT can take up to 90s on DERP)',
        'bridge',
      );
    } else {
      _logChanged('tunnel bridge $host:$port $err', 'bridge');
    }
    return null;
  }
}
