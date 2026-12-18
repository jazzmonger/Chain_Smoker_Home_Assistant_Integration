import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On-controller LAN MQTT passwords (Keychain on iOS). Usernames stay in SharedPreferences.
abstract final class SecurePrefs {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static String _passKey(String hostKey) => 'cst1pot_mqtt_pass:$hostKey';

  static String _grillUserKey(String grillId) => 'cst1pot_grill_mqtt_user:$grillId';
  static String _grillPassKey(String grillId) => 'cst1pot_grill_mqtt_pass:$grillId';
  static const _portalSessionKey = 'cst1pot_portal_session';
  static String _cloudMqttPassKey(String deviceId) =>
      'cst1pot_cloud_mqtt_pass:$deviceId';

  // In-app tailnet identity. Keychain survives app updates and reinstalls,
  // SharedPreferences does not survive a reinstall.
  static const _phoneNodeHostKey = 'cst1pot_phone_node_host';
  static const _phoneTunnelJoinedKey = 'cst1pot_phone_tunnel_joined';

  static Future<String?> readPhoneNodeHost() async {
    try {
      return await _storage.read(key: _phoneNodeHostKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> writePhoneNodeHost(String host) async {
    try {
      await _storage.write(key: _phoneNodeHostKey, value: host);
    } catch (_) {}
  }

  static Future<bool> readPhoneTunnelJoined() async {
    try {
      return (await _storage.read(key: _phoneTunnelJoinedKey)) == '1';
    } catch (_) {
      return false;
    }
  }

  static Future<void> writePhoneTunnelJoined(bool joined) async {
    try {
      if (joined) {
        await _storage.write(key: _phoneTunnelJoinedKey, value: '1');
      } else {
        await _storage.delete(key: _phoneTunnelJoinedKey);
      }
    } catch (_) {}
  }

  static Future<void> writeMqttPass(String hostKey, String pass) async {
    if (hostKey.isEmpty) return;
    await _storage.write(key: _passKey(hostKey), value: pass);
  }

  static Future<String?> readMqttPass(String hostKey) async {
    if (hostKey.isEmpty) return null;
    return _storage.read(key: _passKey(hostKey));
  }

  static Future<void> deleteMqttPass(String hostKey) async {
    if (hostKey.isEmpty) return;
    await _storage.delete(key: _passKey(hostKey));
  }

  /// Move legacy plaintext passwords from SharedPreferences into Keychain.
  static Future<void> writeGrillMqttUser(String grillId, String user) async {
    if (grillId.isEmpty) return;
    await _storage.write(key: _grillUserKey(grillId), value: user);
  }

  static Future<String?> readGrillMqttUser(String grillId) async {
    if (grillId.isEmpty) return null;
    return _storage.read(key: _grillUserKey(grillId));
  }

  static Future<void> writeGrillMqttPass(String grillId, String pass) async {
    if (grillId.isEmpty) return;
    await _storage.write(key: _grillPassKey(grillId), value: pass);
  }

  static Future<String?> readGrillMqttPass(String grillId) async {
    if (grillId.isEmpty) return null;
    return _storage.read(key: _grillPassKey(grillId));
  }

  static Future<void> deleteGrillMqttCreds(String grillId) async {
    if (grillId.isEmpty) return;
    try {
      await _storage.delete(key: _grillUserKey(grillId));
      await _storage.delete(key: _grillPassKey(grillId));
    } catch (_) {}
  }

  static Future<void> writePortalSession(String token) async {
    final v = token.trim();
    if (v.isEmpty) return;
    try {
      await _storage.write(key: _portalSessionKey, value: v);
    } catch (_) {}
  }

  static Future<String?> readPortalSession() async {
    try {
      return await _storage.read(key: _portalSessionKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearPortalSession() async {
    try {
      await _storage.delete(key: _portalSessionKey);
    } catch (_) {}
  }

  static Future<void> writeCloudMqttPass(String deviceId, String pass) async {
    if (deviceId.isEmpty) return;
    try {
      await _storage.write(key: _cloudMqttPassKey(deviceId), value: pass);
    } catch (_) {}
  }

  static Future<String?> readCloudMqttPass(String deviceId) async {
    if (deviceId.isEmpty) return null;
    try {
      return await _storage.read(key: _cloudMqttPassKey(deviceId));
    } catch (_) {
      return null;
    }
  }

  static Future<void> deleteCloudMqttCreds(String deviceId) async {
    if (deviceId.isEmpty) return;
    try {
      await _storage.delete(key: _cloudMqttPassKey(deviceId));
    } catch (_) {}
  }

  static Future<void> migrateLegacyMqttPasswords(
    String legacyPassPrefix,
    SharedPreferences prefs,
  ) async {
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(legacyPassPrefix)) continue;
      final hostKey = key.substring(legacyPassPrefix.length);
      final pass = prefs.getString(key);
      if (pass == null || pass.isEmpty) continue;
      await writeMqttPass(hostKey, pass);
      await prefs.remove(key);
    }
  }
}
