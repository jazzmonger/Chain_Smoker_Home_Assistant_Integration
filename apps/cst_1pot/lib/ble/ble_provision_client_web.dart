import 'dart:async';

/// Web / HA panel: BLE unavailable; satisfies compile-time types for Settings.
class BleProvisionClient {
  BleProvisionClient._();

  static final cook = BleProvisionClient._();

  static bool get setupOwns => false;

  static bool isStalePhoneBond(String err) => false;

  static const int pairCodeNotNeeded = -1;

  static String formatPairCode(int? code) => code == null ? '----' : '$code';

  static BleProvisionClient claimForSetup() => cook;

  bool get isConnected => false;

  String get lastStatusText => 'Bluetooth not available in the HA web panel';

  String get controllerStep => '';

  Future<void> disconnect() async {}

  Future<void> sendCfg(String key, String value) async {}

  Future<void> sendCommand(String ascii, {int? timeoutSec}) async {}

  Future<void> refreshStatus() async {}

  Future<void> readStatusFromCharacteristic() async {}

  Future<void> ensureProvisionConnection({Object? timeout}) async {}

  Future<bool> fetchPairedFromGrill({int attempts = 6}) async => false;

  Future<int?> readPairCode({bool requestPairing = true}) async => null;

  Future<void> waitUntilPaired() async {}

  Future<bool> ensureBleConnectedToGrill() async => false;
}

class Cs1PotBleAdvert {
  Cs1PotBleAdvert({
    required this.name,
    required this.device,
    required this.rssi,
    this.isChainsmoker = true,
  });

  final String name;
  final Object device;
  final int rssi;
  final bool isChainsmoker;
}