/// CST 1-Pot BLE GATT (must match packages/cs1pot_ble.yaml).
abstract final class Cs1PotBle {
  static const serviceUuid = '7c3f0001-8b4a-4e9f-9c1d-2a6b0e5f4d3c';
  static const commandUuid = '7c3f0004-8b4a-4e9f-9c1d-2a6b0e5f4d3c';
  static const statusUuid = '7c3f0003-8b4a-4e9f-9c1d-2a6b0e5f4d3c';
  static const mqttHandoffUuid = '7c3f0005-8b4a-4e9f-9c1d-2a6b0e5f4d3c';
  static const secretsUuid = '7c3f0006-8b4a-4e9f-9c1d-2a6b0e5f4d3c';
  static const namePrefix = 'CST1Pot';

  static final RegExp _advertSuffix = RegExp(r'^CST1Pot-([0-9A-Fa-f]{4,5})$');
  static final RegExp _advertSuffix6 = RegExp(
    r'^CST1Pot-([0-9A-Fa-f]{6})$',
    caseSensitive: false,
  );
  static final RegExp _splitAdvert = RegExp(
    r'^cst1pot-([0-9a-f]{6})$',
    caseSensitive: false,
  );

  /// Portal / cloud device id. Split adverts are `cst1pot-` + 6 hex.
  /// Monolith adverts stay `CST1Pot-` + 4 or 5 hex.
  static String? lanHostFromAdvert(String bleAdvertName) {
    final trimmed = bleAdvertName.trim();
    final split = _splitAdvert.firstMatch(trimmed);
    if (split != null) {
      return 'cst1pot-${split.group(1)!.toLowerCase()}.local';
    }
    final six = _advertSuffix6.firstMatch(trimmed);
    if (six != null) {
      return 'cst1pot-${six.group(1)!.toLowerCase()}.local';
    }
    final m = _advertSuffix.firstMatch(trimmed);
    if (m == null) return null;
    final hex = m.group(1)!.toLowerCase();
    if (hex.length == 4) {
      return 'chainsmoker1pot-$hex.local';
    }
    if (hex.length == 5) {
      return 'chainsmoker1pot-$hex.local';
    }
    return null;
  }

  /// Split advert or host: `cst1pot-` plus six hex digits. The C3 is that radio.
  static bool isSplitHost(String? host) {
    if (host == null) return false;
    var bare = host.trim().toLowerCase();
    if (bare.endsWith('.local')) {
      bare = bare.substring(0, bare.length - '.local'.length);
    }
    return RegExp(r'^cst1pot-[0-9a-f]{6}$').hasMatch(bare);
  }

  static const lanHostPatternHint = 'chainsmoker1pot-XXXXX.local';

  /// Bench unit (BLE advert CST1Pot-D3190).
  static const skipConnectHost = 'chainsmoker1pot-d3190.local';
}
