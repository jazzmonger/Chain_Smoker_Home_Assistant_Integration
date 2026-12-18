import 'lan_host.dart';

/// Invitation for a phone that is joining a controller already set up.
class ControllerJoin {
  const ControllerJoin({required this.deviceId, this.displayName});

  final String deviceId;
  final String? displayName;

  /// Radio advert for this id (`CST1Pot-` plus the six hex digits).
  String get bleAdvertName {
    final suffix = LanHost.grillMacSuffix6(deviceId);
    if (suffix == null || suffix.length != 6) return '';
    return 'CST1Pot-$suffix';
  }
}

/// `cst1pot://join/1/<deviceId>?name=<display name>`
///
/// The line carries the controller id and an optional label. A password,
/// Wi-Fi name, or token is rejected.
abstract final class ControllerJoinUri {
  static const _scheme = 'cst1pot';
  static const _host = 'join';
  static const _version = '1';
  static const _nameMax = 40;

  static const _blockedQuery = {
    'pass',
    'password',
    'wifi',
    'ssid',
    'mqtt',
    'secret',
    'token',
  };

  static String? encode({required String deviceId, String? displayName}) {
    final id = _deviceId(deviceId);
    if (id == null) return null;
    final name = _cleanName(displayName);
    return Uri(
      scheme: _scheme,
      host: _host,
      path: '/$_version/$id',
      queryParameters: name == null ? null : {'name': name},
    ).toString();
  }

  static ControllerJoin? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != _scheme) return null;
    if (uri.host.toLowerCase() != _host) return null;
    final parts = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parts.length != 2 || parts[0] != _version) return null;
    for (final key in uri.queryParameters.keys) {
      if (key.toLowerCase() != 'name') return null;
      if (_blockedQuery.contains(key.toLowerCase())) return null;
    }
    final id = _deviceId(parts[1]);
    if (id == null) return null;
    return ControllerJoin(deviceId: id, displayName: _cleanName(uri.queryParameters['name']));
  }

  static String? _deviceId(String raw) {
    final id = LanHost.normalizeDeviceId(raw.trim());
    if (id == null || id.isEmpty) return null;
    if (!LanHost.isMacUnitHost(id)) return null;
    return id;
  }

  static String? _cleanName(String? raw) {
    if (raw == null) return null;
    final name = raw.replaceAll(RegExp(r'[\r\n\t]'), ' ').trim();
    if (name.isEmpty) return null;
    if (name.length <= _nameMax) return name;
    return name.substring(0, _nameMax);
  }
}
