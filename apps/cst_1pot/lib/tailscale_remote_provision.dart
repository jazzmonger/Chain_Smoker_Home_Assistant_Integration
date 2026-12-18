import 'ble/ble_provision_client.dart';
import 'link_trace.dart';
import 'tailnet_host.dart';

/// Send a grill auth key over BLE and wait for tailnet IP in status lines.
abstract final class TailscaleRemoteProvision {
  static final RegExp _tailnetIp = RegExp(
    r'BLE: tailnet ip (\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})',
    caseSensitive: false,
  );

  /// Safe for Link log (never log full keys).
  static String maskAuthKey(String raw) {
    final k = normalizeAuthKey(raw);
    if (k.isEmpty) return '(none)';
    if (k.length < 18) return '(${k.length} chars)';
    return '${k.substring(0, 12)}…${k.substring(k.length - 4)}';
  }

  static String normalizeAuthKey(String raw) {
    var k = raw.trim();
    if (k.length >= 2 &&
        ((k.startsWith('"') && k.endsWith('"')) ||
            (k.startsWith("'") && k.endsWith("'")))) {
      k = k.substring(1, k.length - 1).trim();
    }
    return k;
  }

  /// Grill BLE only accepts classic auth keys.
  static bool isAuthKey(String raw) {
    final k = normalizeAuthKey(raw);
    return k.startsWith('tskey-auth-') && k.length > 20;
  }

  /// Phone tsnet enroll: auth keys or OAuth one-time access tokens (not API keys).
  static bool isPhoneEnrollKey(String raw) {
    final k = normalizeAuthKey(raw);
    if (k.length < 24 || k.contains(' ')) return false;
    if (k.startsWith('tskey-api-')) return false;
    if (k.startsWith('tskey-auth-')) return true;
    // Device-provisioning OAuth: access_token is passed directly to tailscale up.
    return true;
  }

  static String? phoneEnrollKeyHint(String raw) {
    final k = normalizeAuthKey(raw);
    if (k.isEmpty) return null;
    if (k.startsWith('tskey-api-')) {
      return 'That is a Tailscale API access token (tskey-api-...), not a device key. '
          'On login.tailscale.com/admin/settings/keys choose Generate auth key '
          '(tskey-auth-...), one-time, for the phone only.';
    }
    if (!isPhoneEnrollKey(k)) {
      return 'Paste a one-time tskey-auth-... for this iPhone (not the grill key).';
    }
    return null;
  }

  static Future<void> sendGrillAuthKey(
    BleProvisionClient ble,
    String authKey,
  ) async {
    final k = normalizeAuthKey(authKey);
    if (!isAuthKey(k)) {
      throw StateError('Not a Tailscale auth key (tskey-auth-...).');
    }
    if (!ble.isConnected) {
      throw StateError('Bluetooth is not connected to the controller.');
    }
    final paired = await ble.fetchPairedFromGrill();
    if (!paired) {
      throw StateError(
        'Bluetooth is not paired with the grill. Tap Re-pair, tap Allow on the panel, then send the key again.',
      );
    }
    LinkTrace.instance.enroll(
      'grill key exchange: send TAILSCALE_AUTH_KEY ${maskAuthKey(k)} (${k.length} B)',
    );
    LinkTrace.instance.ble('key exchange send (${k.length} B)');
    await ble.sendCfg('REMOTE_VPN', 'on');
    await ble.sendCfg('TAILSCALE_AUTH_KEY', k);
    await ble.refreshStatus();
    final after = ble.lastStatusText.toLowerCase();
    if (after.contains('pair first')) {
      throw StateError(
        'Grill rejected the key (pair first). Tap Re-pair and Allow on the panel.',
      );
    }
    LinkTrace.instance.ble(ble.lastStatusText);
    LinkTrace.instance.enroll('grill key exchange: status ${ble.lastStatusText}');
  }

  /// Poll BLE status for up to [timeout] after the key is sent.
  static Future<String?> waitForGrillTailnetIp(
    BleProvisionClient ble, {
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      await ble.readStatusFromCharacteristic();
      final text = ble.lastStatusText;
      final m = _tailnetIp.firstMatch(text);
      if (m != null) {
        final ip = m.group(1)!.trim();
        if (TailnetHost.isTailnetIpv4(ip)) return ip;
      }
      if (text.toLowerCase().contains('tailscale error')) {
        throw StateError(text);
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    return null;
  }
}
