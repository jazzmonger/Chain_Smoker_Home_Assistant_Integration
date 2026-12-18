import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../cook_alert.dart';
import '../lan_host.dart';
import '../cook_cmd_summary.dart';
import '../link_trace.dart';
import 'ble_access.dart';
import 'cs1pot_ble_constants.dart';
import 'ble_status_csv.dart';
import 'grill_ble_trust.dart';
import '../onboarding_step.dart';
import '../smoker_hostname.dart';

class Cs1PotBleAdvert {
  Cs1PotBleAdvert({
    required this.name,
    required this.device,
    required this.rssi,
    this.isChainsmoker = true,
  });

  final String name;
  final BluetoothDevice device;
  final int rssi;
  final bool isChainsmoker;
}

/// What BLE can hand the app before MQTT. No username and no password.
class BleDiscoveredSmoker {
  BleDiscoveredSmoker({required this.name, this.ipv4, this.lanHost});

  final String name;
  final String? ipv4;
  final String? lanHost;

  String? get connectHost {
    final ip = ipv4?.trim() ?? '';
    if (LanHost.isIpv4(ip)) return ip;
    final host = lanHost?.trim() ?? '';
    if (host.isEmpty) return null;
    return host;
  }
}

/// The phone holds one Bluetooth link to the controller. That link (the
/// static fields below) is shared by every handle of this class, and only
/// the handle that owns it can scan, connect, write or disconnect. Any other
/// handle reports "not connected" and does nothing.
///
/// The cook link's handle ([cook]) owns Bluetooth by default. A setup screen
/// takes it with [claimForSetup] and gives it back with [releaseFromSetup].
class BleProvisionClient {
  BleProvisionClient._({required bool forSetup}) : _forSetup = forSetup;

  /// Handle for the cook link ([EsphomeLink]).
  static final BleProvisionClient cook = BleProvisionClient._(forSetup: false);

  final bool _forSetup;

  /// Setup handles that have claimed and not released, oldest first.
  static final List<BleProvisionClient> _setupClaims = [];

  /// The one handle that may use the link right now.
  static BleProvisionClient _owner = cook;

  /// Goes up each time the link is closed. A connect that started before the
  /// close sees the change and stops instead of writing into the new link.
  static int _linkGen = 0;

  /// Last Android connection interval asked for on the cook link.
  static ConnectionPriority? _androidCookDuty;

  /// True while a setup screen owns Bluetooth. The cook link must not scan,
  /// connect, disconnect or send commands during that time.
  static bool get setupOwns => _setupClaims.isNotEmpty;

  bool get _mine => identical(_owner, this);

  StateError _notOwner() => StateError(
        _forSetup
            ? 'Not connected. Stay next to the controller and tap Retry.'
            : 'Controller setup is using Bluetooth.',
      );

  /// A setup flow takes Bluetooth and gets its own handle. Call from the
  /// first screen of the flow and pass the handle down. Ownership changes
  /// before this returns. Whatever link was open (the cook link's, or an
  /// older setup screen's) is closed so the flow starts clean.
  static BleProvisionClient claimForSetup() {
    final handle = BleProvisionClient._(forSetup: true);
    final fromCook = _setupClaims.isEmpty;
    _setupClaims.add(handle);
    _owner = handle;
    LinkTrace.instance.ble(
      fromCook
          ? 'setup owns Bluetooth, cook link held off'
          : 'new setup screen owns Bluetooth',
    );
    final cookHadLink = fromCook && _device != null;
    unawaited(_dropLinkAndScan());
    if (cookHadLink) cook.onLinkDown?.call();
    return handle;
  }

  /// This setup flow is finished. Its link is closed and Bluetooth goes back
  /// to the setup screen that claimed before it, or to the cook link.
  Future<void> releaseFromSetup() async {
    if (!_setupClaims.remove(this)) return;
    if (!_mine) return;
    _owner = _setupClaims.isEmpty ? cook : _setupClaims.last;
    LinkTrace.instance.ble(
      _setupClaims.isEmpty
          ? 'setup released Bluetooth, cook link may use it'
          : 'setup screen released Bluetooth to the one before it',
    );
    await _dropLinkAndScan();
  }

  /// Ownership just changed: forget the old owner's link and stop its scan.
  static Future<void> _dropLinkAndScan() async {
    final closing = _closeLink();
    _lastStep = '';
    _lastHandoffIp = '';
    _lastRssi = -120;
    if (FlutterBluePlus.isScanningNow) {
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
    await closing;
  }

  static BluetoothDevice? _device;
  static BluetoothCharacteristic? _command;
  static BluetoothCharacteristic? _status;
  static BluetoothCharacteristic? _handoff;
  static BluetoothCharacteristic? _secrets;
  static StreamSubscription<List<int>>? _statusSub;
  static StreamSubscription<List<int>>? _ipSub;
  static StreamSubscription<List<int>>? _secretsSub;
  static String _lastSecretLine = '';
  static StreamSubscription<BluetoothConnectionState>? _linkSub;

  /// Full status CSV from the controller. Bluetooth is the primary link.
  void Function(String csv)? onStatusCsv;

  /// One `ALERT|id|kind|message` status notify. Not a cook CSV.
  void Function(CookAlert alert)? onCookAlert;
  void Function()? onLinkDown;

  /// Fires when the panel pairing step changes (Back on the controller).
  void Function(String step)? onControllerStep;

  /// Called with the controller IPv4 from ble_ip, including when that address changes.
  void Function(String ipv4)? onBrokerIp;
  static String _lastStatusText = '';
  static String _lastHandoffIp = '';
  static String _lastWifiNetsStatusMsg = '';
  static String _lastStep = '';
  static int _lastRssi = -120;
  static String _connectedAdvertName = '';

  /// BLE advert name for the connected controller (e.g. CST1Pot-86A810).
  String get connectedAdvertName => _mine ? _connectedAdvertName : '';

  /// Android rejects overlapping GATT writes (ERROR_GATT_WRITE_REQUEST_BUSY).
  static Future<void> _writeChain = Future<void>.value();

  /// MAC-based mDNS host from the last BLE advert (CST1Pot-XXXXX).
  String? connectedLanDisplayHost() {
    return Cs1PotBle.lanHostFromAdvert(connectedAdvertName);
  }

  /// Scan only — does not connect. Strongest CST1Pot advert wins.
  Future<String?> peekNearbyLanDisplayHost({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final devices = await scanNearby(timeout: timeout);
    final controllers = devices.where((d) => d.isChainsmoker).toList();
    if (controllers.isEmpty) return null;
    controllers.sort((a, b) => b.rssi.compareTo(a.rssi));
    return Cs1PotBle.lanHostFromAdvert(controllers.first.name);
  }

  int get lastRssi => _mine ? _lastRssi : -120;

  /// Android cook link. Low duty while Wi-Fi still carries commands, so the
  /// shared radio does not stall those commands. Fast once the phone Wi-Fi
  /// radio is down and this link is the cook path. Setup is left alone.
  Future<void> setStandbyDuty({required bool fast}) async {
    if (!Platform.isAndroid || !_mine || _forSetup || setupOwns) return;
    final d = _device;
    if (d == null) return;
    final want = fast ? ConnectionPriority.high : ConnectionPriority.lowPower;
    if (_androidCookDuty == want) return;
    try {
      await d.requestConnectionPriority(connectionPriorityRequest: want);
      _androidCookDuty = want;
      LinkTrace.instance.ble(fast ? 'cook link fast' : 'cook link low duty');
    } catch (e) {
      LinkTrace.instance.ble('cook link duty failed: $e');
    }
  }

  Future<int?> refreshRssi() async {
    if (!_mine) return null;
    final d = _device;
    if (d == null) return null;
    try {
      final rssi = await d.readRssi();
      _lastRssi = rssi;
      return rssi;
    } catch (_) {
      return null;
    }
  }

  /// Closes this handle's link. Does nothing when the other handle owns it.
  Future<void> dispose() => disconnect();

  /// Closes this handle's link. Does nothing when the other handle owns it.
  Future<void> disconnect() async {
    if (!_mine) return;
    await _closeLink();
  }

  /// Forgets the link at once, then closes it. The fields are cleared before
  /// the first await so a new owner never sees the old link.
  static Future<void> _closeLink() async {
    _linkGen++;
    final subs = <StreamSubscription<dynamic>?>[
      _statusSub,
      _ipSub,
      _secretsSub,
      _linkSub,
    ];
    _statusSub = null;
    _ipSub = null;
    _secretsSub = null;
    _linkSub = null;
    final d = _device;
    _device = null;
    _androidCookDuty = null;
    _command = null;
    _status = null;
    _handoff = null;
    _secrets = null;
    _lastSecretLine = '';
    _lastStatusText = '';
    _lastWifiNetsStatusMsg = '';
    _connectedAdvertName = '';
    _writeChain = Future<void>.value();
    for (final sub in subs) {
      try {
        await sub?.cancel();
      } catch (_) {}
    }
    if (d != null) {
      LinkTrace.instance.ble(
        'disconnect ${d.platformName.isEmpty ? d.remoteId.str : d.platformName}',
      );
      try {
        await d.disconnect();
      } catch (_) {}
    }
  }

  bool get isConnected => _mine && _command != null;

  String get lastStatusText => _mine ? _lastStatusText : '';
  String get controllerStep => _mine ? _lastStep : '';

  /// Keep a scan row only when the name is a Chain Smoker.
  /// The controller advertises as CST1Pot-xxxx. A name containing chainsmoker also stays.
  static bool isChainsmokerName(String name) {
    final n = name.trim().toLowerCase();
    if (n.isEmpty) return false;
    if (n.contains('chainsmoker')) return true;
    if (n.startsWith('cst1pot')) return true;
    return false;
  }

  static bool isCs1PotAdvert(ScanResult r) {
    for (final u in r.advertisementData.serviceUuids) {
      if (u.str128.toLowerCase() == Cs1PotBle.serviceUuid) return true;
    }
    final adv = r.advertisementData.advName;
    final plat = r.device.platformName;
    if (adv.startsWith(Cs1PotBle.namePrefix)) return true;
    if (plat.startsWith(Cs1PotBle.namePrefix)) return true;
    return false;
  }

  static String advertName(ScanResult r) {
    final adv = r.advertisementData.advName;
    if (adv.isNotEmpty) return adv;
    final plat = r.device.platformName;
    if (plat.isNotEmpty) return plat;
    return r.device.remoteId.str;
  }

  /// Collect CST1Pot-xxxx adverts for [timeout]; does not connect.
  Future<List<Cs1PotBleAdvert>> scanDevices({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    Object? lastErr;
    for (var attempt = 0; attempt < 4; attempt++) {
      if (!_mine) return const [];
      try {
        await ensureBleReady(abandoned: () => !_mine);
        if (!_mine) return const [];
        await FlutterBluePlus.stopScan();
        await Future<void>.delayed(const Duration(milliseconds: 300));

        final byId = <String, Cs1PotBleAdvert>{};
        StreamSubscription<List<ScanResult>>? sub;

        void absorb(ScanResult r) {
          if (!isCs1PotAdvert(r)) return;
          final id = r.device.remoteId.str;
          final name = advertName(r);
          final existing = byId[id];
          if (existing == null || r.rssi > existing.rssi) {
            byId[id] = Cs1PotBleAdvert(
              name: name,
              device: r.device,
              rssi: r.rssi,
            );
          }
        }

        sub = FlutterBluePlus.onScanResults.listen((results) {
          for (final r in results) {
            absorb(r);
          }
        });
        for (final r in FlutterBluePlus.lastScanResults) {
          absorb(r);
        }

        // iOS hides a peripheral from a service-UUID scan when that UUID is only
        // in the scan response. Match CST1Pot by name after an open scan.
        if (!_mine) {
          await sub.cancel();
          return const [];
        }
        await FlutterBluePlus.startScan(timeout: timeout);
        await Future<void>.delayed(timeout);
        await sub.cancel();
        // The scan now belongs to the new owner. Leave it running.
        if (!_mine) return const [];
        await FlutterBluePlus.stopScan();

        final list = byId.values.toList();
        list.sort((a, b) => b.rssi.compareTo(a.rssi));
        LinkTrace.instance.ble(
          list.isEmpty
              ? 'scan found 0'
              : 'scan ${list.map((d) => '${d.name} ${d.rssi}').join(', ')}',
        );
        return list;
      } catch (e) {
        lastErr = e;
        LinkTrace.instance.ble('scan failed: $e');
        await Future<void>.delayed(Duration(milliseconds: 800 + attempt * 500));
      }
    }
    throw lastErr ?? StateError('Bluetooth scan failed.');
  }

  /// Nearby Bluetooth devices. Chain Smoker units are marked and listed first.
  /// [onUpdate] fires as names appear so the list can be tapped before the
  /// scan window ends. [shouldStop] lets a tap end the scan and connect.
  Future<List<Cs1PotBleAdvert>> scanNearby({
    Duration timeout = const Duration(seconds: 8),
    void Function(List<Cs1PotBleAdvert> found)? onUpdate,
    bool Function()? shouldStop,
  }) async {
    if (!_mine) return const [];
    await ensureBleReady(abandoned: () => !_mine);
    if (!_mine) return const [];
    await FlutterBluePlus.stopScan();
    // A controller the phone still holds does not show up in a scan. Factory
    // reset drops the link on the controller; release it here too. Only this
    // owner's device: closing every connected device dropped the setup link
    // whenever the cook link scanned.
    await disconnect();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!_mine) return const [];
    final byId = <String, Cs1PotBleAdvert>{};

    void absorb(ScanResult r) {
      final name = advertName(r);
      if (!isChainsmokerName(name) && !isCs1PotAdvert(r)) return;
      final id = r.device.remoteId.str;
      final controller = true;
      final existing = byId[id];
      if (existing == null || r.rssi > existing.rssi) {
        byId[id] = Cs1PotBleAdvert(
          name: name,
          device: r.device,
          rssi: r.rssi,
          isChainsmoker: controller,
        );
      }
    }

    List<Cs1PotBleAdvert> snapshot() {
      final list = byId.values.toList();
      list.sort((a, b) {
        if (a.isChainsmoker != b.isChainsmoker) {
          return a.isChainsmoker ? -1 : 1;
        }
        return b.rssi.compareTo(a.rssi);
      });
      return list;
    }

    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        absorb(r);
      }
      onUpdate?.call(snapshot());
    });
    for (final r in FlutterBluePlus.lastScanResults) {
      absorb(r);
    }
    await FlutterBluePlus.startScan(timeout: timeout);
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      if (!_mine || shouldStop?.call() == true) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await sub.cancel();
    // The scan now belongs to the new owner. Leave it running.
    if (!_mine) return const [];
    await FlutterBluePlus.stopScan();
    final list = snapshot();
    LinkTrace.instance.ble(
      list.isEmpty
          ? 'nearby scan found 0'
          : 'nearby ${list.map((d) => '${d.name} ${d.rssi} dBm').join(', ')}',
    );
    return list;
  }

  Future<String> connectTo(
    BluetoothDevice device, {
    String? scanAdvertName,
    int? scanRssi,
  }) async {
    if (!_mine) throw _notOwner();
    await disconnect();
    if (device.isConnected) {
      try {
        await device.connectionState
            .firstWhere((s) => s == BluetoothConnectionState.disconnected)
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    if (!_mine) throw _notOwner();
    final gen = _linkGen;
    device = await _preferSavedBond(
      device,
      (scanAdvertName ?? device.platformName).trim(),
    );
    _device = device;
    if (scanRssi != null) {
      _lastRssi = scanRssi;
    }
    LinkTrace.instance.ble(
      'connect ${scanAdvertName ?? device.platformName} ${device.remoteId.str}',
    );
    await FlutterBluePlus.stopScan();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    // Discovery can come back without the CST1Pot service. Drop the link,
    // wait 1 s, connect and discover once more. Only then is it an error.
    var found = false;
    for (var round = 0; round < 2 && !found; round++) {
      if (round == 1) {
        LinkTrace.instance.ble(
          'CST1Pot service missing after discovery, reconnect once',
        );
        try {
          await device.disconnect();
        } catch (_) {}
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      await _openLink(device, gen);
      final services = await _discoverTraced(
        device,
        round == 0 ? 'connect' : 'reconnect',
      );
      await _stopIfClosed(gen, device);
      found = _bindCharacteristics(services);
    }
    if (!found) {
      await disconnect();
      throw StateError('CST1Pot GATT service not found');
    }
    LinkTrace.instance.bleLinkSessionReset();
    final status = _status;
    if (status != null) {
      var notifying = false;
      try {
        await status.setNotifyValue(true);
        notifying = true;
      } catch (_) {}
      await _stopIfClosed(gen, device);
      if (notifying) {
        _statusSub = status.onValueReceived.listen((data) {
          final csv = utf8.decode(data, allowMalformed: true);
          _dispatchStatus(csv);
        });
      }
    }
    final secrets = _secrets;
    if (secrets != null) {
      var notifying = false;
      try {
        await secrets.setNotifyValue(true);
        notifying = true;
      } catch (_) {}
      await _stopIfClosed(gen, device);
      if (notifying) {
        _secretsSub = secrets.onValueReceived.listen((data) {
          _lastSecretLine = utf8.decode(data, allowMalformed: true).trim();
          LinkTrace.instance.ble('secret notify ${_lastSecretLine.isEmpty ? '(empty)' : '…'}');
        });
      }
    }
    final handoff = _handoff;
    if (handoff != null) {
      var notifying = false;
      try {
        await handoff.setNotifyValue(true);
        notifying = true;
      } catch (_) {}
      await _stopIfClosed(gen, device);
      if (notifying) {
        _ipSub = handoff.onValueReceived.listen((data) {
          final raw = utf8.decode(data, allowMalformed: true).trim();
          LinkTrace.instance.ble('handoff notify $raw');
          final ip = _ipFromHandoff(data);
          if (ip != null) {
            _lastHandoffIp = ip;
            onBrokerIp?.call(ip);
          }
        });
      }
    }
    _linkSub = device.connectionState.listen((s) {
      if (gen != _linkGen) return;
      if (s == BluetoothConnectionState.disconnected) {
        LinkTrace.instance.ble('link down');
        // GATT is gone: report not connected so link state / data path follow.
        _command = null;
        _status = null;
        _handoff = null;
        _secrets = null;
        _lastSecretLine = '';
        onLinkDown?.call();
      }
    });
    await _waitBleGattReady(device);
    await _stopIfClosed(gen, device);
    try {
      await readStatusFromCharacteristic();
    } catch (_) {}
    final advert = await resolveAdvertName(device, scanAdvertName: scanAdvertName);
    await _stopIfClosed(gen, device);
    _connectedAdvertName = advert;
    return advert;
  }

  /// Stops a connect whose link was closed under it (setup took Bluetooth,
  /// or the same owner disconnected). The device is hung up unless the
  /// current link is using it.
  Future<void> _stopIfClosed(int gen, BluetoothDevice device) async {
    if (gen == _linkGen && _mine) return;
    if (_device?.remoteId != device.remoteId) {
      try {
        await device.disconnect();
      } catch (_) {}
    }
    throw _mine ? StateError('Bluetooth link was closed. Try again.') : _notOwner();
  }

  /// Opens the link itself: three connect attempts, then the MTU.
  Future<void> _openLink(BluetoothDevice device, int gen) async {
    // mtu:null so the connect wait is the link itself. A 512-byte MTU request
    // inside that wait was timing out on Android even though the controller
    // was already on the scan list. requestMtu below uses 185.
    Object? connectErr;
    for (var attempt = 0; attempt < 3; attempt++) {
      await _stopIfClosed(gen, device);
      try {
        await device.connect(
          license: License.nonprofit,
          timeout: const Duration(seconds: 20),
          mtu: null,
        );
        connectErr = null;
        break;
      } catch (e) {
        connectErr = e;
        LinkTrace.instance.ble('connect attempt ${attempt + 1} failed: $e');
        await _stopIfClosed(gen, device);
        try {
          await device.disconnect();
        } catch (_) {}
        if (attempt < 2) {
          await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
        }
      }
    }
    await _stopIfClosed(gen, device);
    if (connectErr != null) {
      throw connectErr;
    }
    // Android starts on a slow connection interval. Setup sends a run of CFG
    // lines and polls status, so ask for the fast one while setup owns it.
    // The cook link sets its own interval in [setStandbyDuty].
    if (_forSetup && Platform.isAndroid) {
      try {
        await device.requestConnectionPriority(
          connectionPriorityRequest: ConnectionPriority.high,
        );
        LinkTrace.instance.ble('connection priority high');
      } catch (e) {
        LinkTrace.instance.ble('connection priority high failed: $e');
      }
    }
    try {
      await device.requestMtu(185);
    } catch (_) {}
    await _stopIfClosed(gen, device);
  }

  /// Picks the CST1Pot characteristics out of [services]. False when the
  /// command characteristic is missing.
  static bool _bindCharacteristics(List<BluetoothService> services) {
    _command = null;
    _status = null;
    _handoff = null;
    _secrets = null;
    for (final s in services) {
      if (s.uuid.str128.toLowerCase() != Cs1PotBle.serviceUuid) continue;
      for (final c in s.characteristics) {
        final u = c.uuid.str128.toLowerCase();
        if (u == Cs1PotBle.commandUuid) {
          _command = c;
        } else if (u == Cs1PotBle.statusUuid) {
          _status = c;
        } else if (u == Cs1PotBle.mqttHandoffUuid) {
          _handoff = c;
        } else if (u == Cs1PotBle.secretsUuid) {
          _secrets = c;
        }
      }
    }
    return _command != null;
  }

  /// discoverServices with every returned service UUID on the Link log.
  Future<List<BluetoothService>> _discoverTraced(
    BluetoothDevice device,
    String where,
  ) async {
    final started = DateTime.now();
    try {
      final services = await device.discoverServices();
      final ms = DateTime.now().difference(started).inMilliseconds;
      final list = services
          .map((s) => '${s.uuid.str128}(${s.characteristics.length})')
          .join(' ');
      LinkTrace.instance.ble(
        '$where discover ${services.length} services in $ms ms: $list',
      );
      return services;
    } catch (e) {
      final ms = DateTime.now().difference(started).inMilliseconds;
      LinkTrace.instance.ble('$where discover failed after $ms ms: $e');
      rethrow;
    }
  }

  Future<void> _waitBleGattReady(BluetoothDevice device) async {
    for (var i = 0; i < 40; i++) {
      if (device.isConnected && _command != null) {
        await Future<void>.delayed(const Duration(milliseconds: 450));
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('Bluetooth link not ready. Tap Rescan and try again.');
  }

  Future<void> _rediscoverGatt(BluetoothDevice device) async {
    final gen = _linkGen;
    _command = null;
    _status = null;
    _handoff = null;
    _secrets = null;
    final services = await _discoverTraced(device, 'rediscover');
    await _stopIfClosed(gen, device);
    _bindCharacteristics(services);
    if (_status != null) {
      try {
        await _status!.setNotifyValue(true);
      } catch (_) {}
    }
    await _waitBleGattReady(device);
  }

  /// Prefer the scan advert (iOS often leaves [platformName] as the fallback "CST1Pot").
  static Future<String> resolveAdvertName(
    BluetoothDevice device, {
    String? scanAdvertName,
  }) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      final candidates = <String>[
        if (scanAdvertName != null && scanAdvertName.isNotEmpty) scanAdvertName,
        device.platformName,
        device.advName,
      ];
      for (final name in candidates) {
        if (name.isEmpty) continue;
        if (Cs1PotBle.lanHostFromAdvert(name) != null) return name;
      }
      if (attempt < 5) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    final plat = device.platformName;
    if (plat.isNotEmpty) return plat;
    final adv = device.advName;
    if (adv.isNotEmpty) return adv;
    return device.remoteId.str;
  }

  static String advertNameFromDevice(BluetoothDevice device) {
    final plat = device.platformName;
    if (Cs1PotBle.lanHostFromAdvert(plat) != null) return plat;
    final adv = device.advName;
    if (Cs1PotBle.lanHostFromAdvert(adv) != null) return adv;
    if (plat.startsWith(Cs1PotBle.namePrefix)) return plat;
    return plat.isNotEmpty ? plat : device.remoteId.str;
  }

  /// Scan, connect, read the controller address, then drop Bluetooth.
  /// Does not ask for Wi-Fi, a pair code, or MQTT credentials.
  Future<BleDiscoveredSmoker?> discoverSmoker({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    var devices = await scanDevices(timeout: timeout);
    if (devices.isEmpty) {
      devices = await _scanByName(timeout: const Duration(seconds: 6));
    }
    if (devices.isEmpty) return null;
    final picked = devices.first;
    final name = await connectTo(picked.device, scanAdvertName: picked.name);
    String? ip;
    final handoff = _handoff;
    if (handoff != null) {
      try {
        ip = _ipFromHandoff(await handoff.read());
      } catch (_) {}
    }
    await disconnect();
    return BleDiscoveredSmoker(
      name: name,
      ipv4: ip,
      lanHost: Cs1PotBle.lanHostFromAdvert(name),
    );
  }

  Future<List<Cs1PotBleAdvert>> _scanByName({required Duration timeout}) async {
    if (!_mine) return const [];
    await ensureBleReady(abandoned: () => !_mine);
    if (!_mine) return const [];
    await FlutterBluePlus.stopScan();
    final byId = <String, Cs1PotBleAdvert>{};
    void absorb(ScanResult r) {
      if (!isCs1PotAdvert(r)) return;
      final id = r.device.remoteId.str;
      final name = advertName(r);
      final existing = byId[id];
      if (existing == null || r.rssi > existing.rssi) {
        byId[id] = Cs1PotBleAdvert(name: name, device: r.device, rssi: r.rssi);
      }
    }

    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        absorb(r);
      }
    });
    for (final r in FlutterBluePlus.lastScanResults) {
      absorb(r);
    }
    await FlutterBluePlus.startScan(timeout: timeout);
    await Future<void>.delayed(timeout);
    await sub.cancel();
    if (!_mine) return const [];
    await FlutterBluePlus.stopScan();
    final list = byId.values.toList();
    list.sort((a, b) => b.rssi.compareTo(a.rssi));
    return list;
  }

  /// Broker address from the controller, when the handoff value is present.
  Future<String?> readBrokerIpv4() async {
    if (!_mine) return null;
    final handoff = _handoff;
    if (handoff == null) {
      return _lastHandoffIp.isEmpty ? null : _lastHandoffIp;
    }
    try {
      final ip = _ipFromHandoff(await handoff.read());
      if (ip != null) {
        _lastHandoffIp = ip;
        return ip;
      }
    } catch (_) {}
    return _lastHandoffIp.isEmpty ? null : _lastHandoffIp;
  }

  static String? _ipFromHandoff(List<int> raw) {
    final text = utf8.decode(raw, allowMalformed: true).trim();
    final parts = text.split(',');
    if (parts.isEmpty) return null;
    final ip = parts.first.trim();
    if (!LanHost.isIpv4(ip)) return null;
    return ip;
  }

  /// iOS often drops GATT while the portal or Wi-Fi screens are open. Reconnect
  /// using the last advert name before CFG writes during onboarding.
  Future<void> ensureProvisionConnection({
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (!_mine) throw _notOwner();
    if (isConnected) {
      try {
        await readStatusFromCharacteristic();
      } catch (_) {}
      return;
    }
    final advert = _connectedAdvertName.trim();
    if (advert.isEmpty) {
      throw StateError(
        'Not connected. Stay next to the controller and tap Retry.',
      );
    }
    try {
      await _reconnectByAdvert(advert, timeout);
    } finally {
      // A failed connect clears the name. Keep it, so the next retry still
      // looks for this controller instead of giving up at once.
      if (_mine && !isConnected && _connectedAdvertName.isEmpty) {
        _connectedAdvertName = advert;
      }
    }
  }

  Future<void> _reconnectByAdvert(String advert, Duration timeout) async {
    final existing = _device;
    if (existing != null) {
      try {
        await connectTo(existing, scanAdvertName: advert);
        return;
      } catch (_) {
        // Hang up the half-open link; a held controller hides from the scan.
        await disconnect();
      }
    }
    final deadline = DateTime.now().add(timeout);
    Object? lastErr;
    while (DateTime.now().isBefore(deadline)) {
      if (!_mine) throw _notOwner();
      try {
        final left = deadline.difference(DateTime.now());
        final scanSec = left.inSeconds.clamp(4, 10);
        final devices = await scanDevices(timeout: Duration(seconds: scanSec));
        Cs1PotBleAdvert? match;
        for (final d in devices) {
          if (d.name == advert) {
            match = d;
            break;
          }
        }
        if (match != null) {
          await connectTo(match.device, scanAdvertName: match.name);
          await Future<void>.delayed(const Duration(milliseconds: 250));
          return;
        }
        if (devices.length == 1 && devices.first.isChainsmoker) {
          await connectTo(
            devices.first.device,
            scanAdvertName: devices.first.name,
          );
          await Future<void>.delayed(const Duration(milliseconds: 250));
          return;
        }
      } catch (e) {
        lastErr = e;
      }
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    if (lastErr != null) {
      throw StateError('Not connected. Stay next to the controller and tap Retry.');
    }
    throw StateError('Not connected. Stay next to the controller and tap Retry.');
  }

  Future<String> scanAndConnect({
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final devices = await scanDevices(timeout: timeout);
    if (devices.isEmpty) {
      throw StateError(
        'No CST1Pot found. Stand near the controller, confirm BLE advert CST1Pot-xxxx, retry.',
      );
    }
    return connectTo(devices.first.device);
  }

  /// Status is field 15; prefer full CSV parse (ignores truncated notifies).
  static String _statusCsvToText(List<int> data) {
    final csv = utf8.decode(data, allowMalformed: true);
    final parsed = BleStatusCsv.tryParse(csv);
    if (parsed != null) return parsed.statusMsg;
    const fieldsBeforeStatus = 14;
    var idx = 0;
    for (var n = 0; n < fieldsBeforeStatus; n++) {
      final next = csv.indexOf(',', idx);
      if (next < 0) {
        return '';
      }
      idx = next + 1;
    }
    return csv.substring(idx).trim();
  }

  int _bleWriteChunkSize() {
    final mtu = _device?.mtuNow ?? 23;
    final payload = mtu > 23 ? mtu - 3 : 20;
    if (payload < 20) return 20;
    if (payload > 180) return 180;
    return payload;
  }

  /// [timeoutSec] is only for the write that starts pairing: the user has to
  /// answer on the panel and on the phone before the controller acknowledges it.
  Future<void> sendCommand(String ascii, {int? timeoutSec}) async {
    if (!_mine) throw _notOwner();
    final prev = _writeChain;
    final done = Completer<void>();
    _writeChain = prev.then((_) async {
      try {
        await _sendCommandUnlocked(ascii, timeoutSec: timeoutSec);
        done.complete();
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    await done.future;
  }

  static bool _isGattWriteBusy(Object e) {
    final m = e.toString().toLowerCase();
    return m.contains('write_request_busy') ||
        m.contains('gatt_write') && m.contains('busy') ||
        m.contains('returned 201') ||
        m.contains('apple-code: 17') ||
        (m.contains('insufficient') && !isPairingRefused(e));
  }

  /// The controller refused the write because this phone is not paired with
  /// it (or the pairing just failed). Retrying would only ask the user again.
  static bool isPairingRefused(Object e) {
    final m = e.toString().toLowerCase();
    return m.contains('authentication is insufficient') ||
        m.contains('encryption is insufficient') ||
        m.contains('insufficient authentication') ||
        m.contains('insufficient encryption') ||
        m.contains('insuf_authentication') ||
        m.contains('insuf_encryption') ||
        m.contains('apple-code: 5') ||
        m.contains('apple-code: 15') ||
        m.contains('peer removed pairing');
  }

  /// The phone still holds a key the controller no longer has (factory reset,
  /// or another phone was paired since).
  static bool isStalePhoneBond(Object e) =>
      e.toString().toLowerCase().contains('peer removed pairing');

  static bool _isDisconnectedWrite(Object e) {
    final m = e.toString().toLowerCase();
    return m.contains('fbp-code: 6') ||
        m.contains('device is disconnected') ||
        m.contains('not connected');
  }

  /// The radio link dropped. iOS does this while it saves a pairing. It is
  /// not a refused pair, and the next connect uses the saved bond.
  static bool isLinkDrop(Object e) {
    if (isPairingRefused(e)) return false;
    if (e is TimeoutException) return false;
    final m = e.toString().toLowerCase();
    if (m.contains('timeoutexception')) return false;
    return _isDisconnectedWrite(e) ||
        m.contains('disconnected') ||
        m.contains('connection timeout') ||
        m.contains('connection has timed out');
  }

  Future<void> _writeCharacteristic(
    BluetoothCharacteristic c,
    List<int> slice, {
    required bool withoutResponse,
    int? timeoutSec,
  }) async {
    const maxAttempts = 10;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        if (timeoutSec != null) {
          await c.write(
            slice,
            withoutResponse: withoutResponse,
            timeout: timeoutSec,
          );
        } else {
          await c.write(slice, withoutResponse: withoutResponse);
        }
        if (!withoutResponse) {
          await Future<void>.delayed(const Duration(milliseconds: 12));
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 8));
        }
        return;
      } catch (e) {
        if (!_isGattWriteBusy(e) || attempt + 1 >= maxAttempts) {
          rethrow;
        }
        await Future<void>.delayed(
          Duration(milliseconds: 35 + attempt * 40),
        );
      }
    }
  }

  Future<void> _sendCommandUnlocked(String ascii, {int? timeoutSec}) async {
    for (var linkAttempt = 0; linkAttempt < 2; linkAttempt++) {
      // Queued before the other handle took Bluetooth: do not write on its link.
      if (!_mine) throw _notOwner();
      var c = _command;
      if (c == null) {
        await ensureProvisionConnection(timeout: const Duration(seconds: 12));
        c = _command;
      }
      if (c == null) {
        throw StateError(
          'Not connected. Stay next to the controller and tap Retry.',
        );
      }
    final logLine = ascii.length > 56 ? '${ascii.substring(0, 52)}…' : ascii;
    final cook = CookCmdSummary.fromBleAscii(ascii);
    if (cook != null) {
      LinkTrace.instance.cmdOut('BLE', cook);
    } else if (logLine == 'CFG STATUS' || logLine == 'CFG HOST') {
      LinkTrace.instance.bleRoutineWrite(logLine);
    } else {
      LinkTrace.instance.ble('write $logLine');
    }
    final data = utf8.encode('$ascii\n');
      final chunk = _bleWriteChunkSize();
      final props = c.properties;
      /* CFG lines are written with response: the controller acknowledges
         each write before the next one goes out, so a line cannot be lost
         when its command queue is full. A full queue (iOS apple-code 17) is
         retried in _writeCharacteristic. Cook lines keep
         write-without-response when the characteristic offers it. */
      final isCfg = ascii.startsWith('CFG ');
      final withoutResponse =
          !(isCfg && props.write) && props.writeWithoutResponse;
      try {
        for (var i = 0; i < data.length; i += chunk) {
          final end = i + chunk < data.length ? i + chunk : data.length;
          final slice = data.sublist(i, end);
          await _writeCharacteristic(
            c,
            slice,
            withoutResponse: withoutResponse,
            timeoutSec: timeoutSec,
          );
        }
        return;
      } catch (e) {
        if (linkAttempt == 0 &&
            _mine &&
            _isDisconnectedWrite(e) &&
            _device != null) {
          LinkTrace.instance.ble('write dropped link, reconnect once');
          try {
            final d = _device!;
            if (!d.isConnected) {
              await d.connect(
                license: License.nonprofit,
                timeout: const Duration(seconds: 12),
                mtu: null,
              );
            }
            await _rediscoverGatt(d);
          } catch (_) {}
          continue;
        }
        rethrow;
      }
    }
    throw StateError(
      'Not connected. Stay next to the controller and tap Retry.',
    );
  }

  Future<void> sendCfg(String key, String value) async {
    await sendCommand('CFG $key $value');
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  void _noteStatus(BleStatusCsv parsed) {
    _lastStatusText = parsed.statusMsg;
    if (parsed.controllerStep.isNotEmpty && parsed.controllerStep != _lastStep) {
      _lastStep = parsed.controllerStep;
      onControllerStep?.call(_lastStep);
    } else if (parsed.controllerStep.isNotEmpty) {
      _lastStep = parsed.controllerStep;
    }
    if (parseSmokerWifiNets(parsed.statusMsg) != null) {
      _lastWifiNetsStatusMsg = parsed.statusMsg;
    }
  }

  Future<void> _reconnectProvisionLinkIfDown({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (isConnected) return;
    try {
      await ensureProvisionConnection(timeout: timeout);
    } catch (_) {}
  }

  /// Tell the controller which step is next, and wait until it is showing that step.
  Future<bool> acknowledgeStep(
    String step, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    await sendCfg('SETUP_STEP', step);
    final deadline = DateTime.now().add(timeout);
    var polls = 0;
    while (DateTime.now().isBefore(deadline)) {
      await _reconnectProvisionLinkIfDown();
      polls++;
      if (polls.isOdd) {
        try {
          await sendCommand('CFG STATUS');
          await Future<void>.delayed(const Duration(milliseconds: 90));
        } catch (_) {}
      } else {
        await readStatusFromCharacteristic();
      }
      if (_lastStep == step) return true;
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }
    return false;
  }

  bool get _wifiChoiceAcked =>
      _lastStep.isEmpty || _lastStep == 'Choose Wifi Network on phone';

  /// Push MAC-based LAN host + MQTT device id to controller NVS (requires pair).
  Future<void> syncLanHostnameToSmoker(String displayHost) async {
    final deviceId = LanHost.mqttDeviceIdFromDisplayHost(displayHost);
    if (deviceId == null) return;
    await _pushCanonicalDeviceId(deviceId);
  }

  /// Reset LAN + MQTT to immutable `chainsmoker1pot-XXXX` from BLE advert name.
  Future<void> syncGrillCanonicalIdentity(String bleAdvertName) async {
    final display = Cs1PotBle.lanHostFromAdvert(bleAdvertName);
    if (display == null) return;
    final deviceId = LanHost.esphomeDeviceName(display);
    if (!LanHost.isLegacyMacHost(deviceId)) return;
    await _pushCanonicalDeviceId(deviceId);
  }

  Future<void> _pushCanonicalDeviceId(String deviceId) async {
    if (deviceId.isEmpty) return;
    await sendCfg('LAN_HOST', deviceId);
    await sendCfg('MQTT_ID', deviceId);
  }

  static final RegExp _hostFromStatus = RegExp(
    r'BLE:\s*host\s+(\S+)',
    caseSensitive: false,
  );

  /// Read hostname from controller over BLE (`CFG HOST`).
  Future<String?> queryLanHostname() async {
    await sendCommand('CFG HOST');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final fromStatus = _parseHostFromStatus(_lastStatusText);
    if (fromStatus != null) return fromStatus;
    final c = _status;
    if (c != null) {
      try {
        final raw = await c.read();
        final text = _statusCsvToText(raw);
        return _parseHostFromStatus(text);
      } catch (_) {}
    }
    return null;
  }

  String? _parseHostFromStatus(String text) {
    final m = _hostFromStatus.firstMatch(text);
    if (m == null) return null;
    return LanHost.normalizeDisplay(m.group(1));
  }

  Future<void> applyWifi() async {
    try {
      await sendCommand('CFG APPLY');
    } catch (e) {
      final t = e.toString().toLowerCase();
      // The radio reboots as soon as it saves the network. A dropped write
      // after that command is the controller leaving Bluetooth, not a failure.
      if (t.contains('disconnected') || t.contains('fbp-code: 6')) {
        return;
      }
      rethrow;
    }
  }

  static bool isWifiJoinedStatus(String statusText) {
    return statusText.contains('BLE: wifi joined');
  }

  static bool isWifiFailedStatus(String statusText) {
    return statusText.contains('BLE: wifi failed');
  }

  /// Scan still running. A real join failure is not retried here.
  static bool isWifiJoinBusyStatus(String statusText) {
    return isWifiFailedStatus(statusText) &&
        statusText.toLowerCase().contains('busy');
  }

  static String wifiJoinFailureUserMessage(String statusText) {
    final t = statusText.trim();
    final lower = t.toLowerCase();
    if (lower.contains('handshake timed out') ||
        lower.contains('weak signal')) {
      return 'Wi-Fi join timed out. Move the controller closer to the router, '
          'wait a few seconds, and tap Retry (password can be correct).';
    }
    if (lower.contains('wrong password')) {
      return 'Wi-Fi join failed. If the password is correct, tap Retry once '
          'after moving closer to the router — Bluetooth can interrupt the first try.';
    }
    if (lower.contains('busy')) {
      return 'Controller was still scanning Wi-Fi. Wait a moment and tap Retry.';
    }
    return 'Wi-Fi join failed: $t';
  }

  /// True when the radio STA has an IP (handoff char or status line).
  Future<bool> hasControllerStaIp() async {
    final ip = await readBrokerIpv4();
    if (ip != null) return true;
    if (!isConnected) return false;
    await readStatusFromCharacteristic();
    return isWifiJoinedStatus(_lastStatusText);
  }

  /// After [applyWifi], wait until STA is up. Uses handoff `ip,device,cst,1883`
  /// because the status line often stays `BLE: unpaired` after reconnect while
  /// Wi-Fi is already joined.
  Future<String> waitForControllerLanIp({
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final started = DateTime.now();
    final deadline = started.add(timeout);
    var ticks = 0;
    var busyRetries = 0;
    var sawJoining = false;
    while (DateTime.now().isBefore(deadline)) {
      if (!_mine) throw _notOwner();
      await _reconnectProvisionLinkIfDown();
      if (isConnected) {
        final ip = await readBrokerIpv4();
        if (ip != null) return ip;
        await readStatusFromCharacteristic();
        if (isWifiJoinedStatus(_lastStatusText)) {
          final ip2 = await readBrokerIpv4();
          if (ip2 != null) return ip2;
          final m = RegExp(r'joined\s+(\d+\.\d+\.\d+\.\d+)').firstMatch(_lastStatusText);
          if (m != null) return m.group(1)!;
        }
        if (isWifiFailedStatus(_lastStatusText)) {
          /* APPLY landed while the scan was still running. One short retry.
             Any other failure already put the panel back on Choose Wi-Fi. */
          if (isWifiJoinBusyStatus(_lastStatusText) && busyRetries < 1) {
            busyRetries++;
            LinkTrace.instance.ble('wifi join busy, retry APPLY once');
            await Future<void>.delayed(const Duration(seconds: 1));
            await ensureProvisionConnection();
            await applyWifi();
            continue;
          }
          throw StateError(wifiJoinFailureUserMessage(_lastStatusText));
        }
        final joining = _lastStatusText.contains('BLE: wifi joining') ||
            _lastStep == PanelSetupStep.connectingToWifi ||
            _lastStep == PanelSetupStep.wifiJoined;
        if (joining) sawJoining = true;
        final backOnChoose = _lastStep == PanelSetupStep.chooseWifiOnPhone &&
            !joining &&
            !isWifiJoinedStatus(_lastStatusText);
        if (sawJoining && backOnChoose) {
          throw StateError(
            'Controller could not join Wi-Fi. Check the password and try again.',
          );
        }
        final staleChoose = backOnChoose &&
            DateTime.now().difference(started) > const Duration(seconds: 12);
        if (staleChoose) {
          throw StateError(
            'Controller could not join Wi-Fi. Check the password and try again.',
          );
        }
      } else if (ticks % 6 == 0) {
        try {
          await scanAndConnect(timeout: const Duration(seconds: 12));
        } catch (_) {}
      }
      ticks++;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw StateError(
      'Timed out waiting for controller Wi-Fi. Last status: $_lastStatusText',
    );
  }

  /// After [applyWifi], wait for STA (see [waitForControllerLanIp]).
  Future<void> waitWifiJoinResult({
    Duration timeout = const Duration(seconds: 90),
  }) async {
    await waitForControllerLanIp(timeout: timeout);
  }

  /// After [applyWifi], return as soon as the controller STA has a LAN IP.
  Future<String> waitForWifiProvisionComplete({
    Duration timeout = const Duration(seconds: 90),
  }) async {
    return waitForControllerLanIp(timeout: timeout);
  }

  /// Waits for STA IP, reads handoff once more, then drops BLE so the radio
  /// can shut down advertising after provisioning.
  Future<String> finishAfterWifiProvision({
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final ip = await waitForControllerLanIp(timeout: timeout);
    if (isConnected) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await readBrokerIpv4();
      /* Radio keeps advertising until this step. Then it may drop the link. */
      await sendCfg('SETUP_STEP', PanelSetupStep.ready);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await disconnect();
    return ip;
  }

  /// Pairing is a Bluetooth bond with a 6-digit comparison. The controller
  /// refuses `CFG PAIR` until the link is encrypted, which makes the phone show
  /// its pairing prompt and the panel show the same code with Allow / Deny.
  /// The write is acknowledged only after both are answered, so it runs in the
  /// background while [readPairCode] and [waitUntilPaired] read the status.
  static const int pairCodeNotNeeded = -1;
  static const int _pairWriteTimeoutSec = 45;

  Future<void>? _pairWrite;
  bool _pairWriteDone = false;
  Object? _pairWriteError;

  bool get _pairWritePending => _pairWrite != null && !_pairWriteDone;

  static String formatPairCode(int code) => code.toString().padLeft(6, '0');

  Future<void> _androidBond() async {
    if (!Platform.isAndroid) return;
    final d = _device;
    if (d == null) return;
    // Already paired: createBond would put a new request on the phone and a
    // code on the controller. The saved bond encrypts the link.
    if (await _androidHasBond()) {
      LinkTrace.instance.ble('already paired; not starting a new pair');
      return;
    }
    await d.createBond(timeout: _pairWriteTimeoutSec);
  }

  /// Android only: true when the phone holds a saved pairing for this
  /// controller (this address, or the same advert name).
  Future<bool> _androidHasBond() async {
    if (!Platform.isAndroid) return false;
    final d = _device;
    if (d == null) return false;
    try {
      final st = await d.bondState.first.timeout(const Duration(seconds: 2));
      if (st == BluetoothBondState.bonded) return true;
    } catch (_) {}
    try {
      final bonded = await FlutterBluePlus.bondedDevices;
      final id = d.remoteId.str.toLowerCase();
      final name = (_connectedAdvertName.isNotEmpty
              ? _connectedAdvertName
              : d.platformName)
          .trim();
      for (final b in bonded) {
        if (b.remoteId.str.toLowerCase() == id) return true;
        final n = b.platformName.trim();
        if (name.isNotEmpty && n == name) return true;
      }
    } catch (_) {}
    return false;
  }

  /// Use the phone's saved pairing for this advert when the scan address is a
  /// different device. Connecting to the unpaired address is what starts a new
  /// pair request.
  Future<BluetoothDevice> _preferSavedBond(
    BluetoothDevice scanned,
    String advertName,
  ) async {
    if (!Platform.isAndroid) return scanned;
    final want = advertName.trim();
    if (want.isEmpty) return scanned;
    try {
      final bonded = await FlutterBluePlus.bondedDevices;
      for (final b in bonded) {
        if (b.remoteId == scanned.remoteId) return scanned;
      }
      for (final b in bonded) {
        if (b.platformName.trim() == want) {
          LinkTrace.instance.ble(
            'saved pairing $want ${b.remoteId.str}',
          );
          return b;
        }
      }
    } catch (_) {}
    return scanned;
  }

  /// Android only: forget the phone's saved pairing for the controller, so the
  /// user does not have to open Bluetooth settings. iPhone has no call for this.
  Future<bool> _androidForgetBond() async {
    if (!Platform.isAndroid) return false;
    final d = _device;
    if (d == null) return false;
    try {
      await d.removeBond();
      LinkTrace.instance.ble('old pairing removed on the phone');
      return true;
    } catch (e) {
      LinkTrace.instance.ble('remove pairing failed: $e');
      return false;
    }
  }

  /// Bond, then one acknowledged write. On Android, when the phone came in
  /// with a saved pairing and the controller refuses it, the saved pairing is
  /// removed and the bond and write run once more. [anyFailure] is for setup,
  /// where a new pairing follows anyway and a stale key can also show up as a
  /// dropped link.
  Future<void> _bondedWrite(String line, {required bool anyFailure}) async {
    final hadBond = await _androidHasBond();
    try {
      await _androidBond();
      await sendCommand(line, timeoutSec: _pairWriteTimeoutSec);
    } catch (e) {
      // A bonded phone can fail the first encrypted write while the saved key
      // is still coming up. That is not a new pair. Deleting the bond here is
      // what put a pairing request on a phone that was already paired.
      if (hadBond && isPairingRefused(e) && !isStalePhoneBond(e)) {
        LinkTrace.instance.ble('saved pairing still held; retrying the write');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await sendCommand(line, timeoutSec: _pairWriteTimeoutSec);
        return;
      }
      final stale = isStalePhoneBond(e) || isPairingRefused(e);
      if (!hadBond || !(stale || anyFailure)) rethrow;
      LinkTrace.instance.ble('saved pairing refused: $e');
      if (!await _androidForgetBond()) rethrow;
      await _androidBond();
      await sendCommand(line, timeoutSec: _pairWriteTimeoutSec);
    }
  }

  void _startPairWrite() {
    if (_pairWritePending) return;
    _pairWriteDone = false;
    _pairWriteError = null;
    _pairWrite = () async {
      try {
        await _bondedWrite('CFG PAIR', anyFailure: true);
      } catch (e) {
        _pairWriteError = e;
        LinkTrace.instance.ble('pairing failed: $e');
      } finally {
        _pairWriteDone = true;
      }
    }();
  }

  Future<void> requestPairing() async {
    final d = _device;
    if (d != null) {
      await _waitBleGattReady(d);
    }
    _startPairWrite();
  }

  /// Cook link. One acknowledged write. A phone that is already paired encrypts
  /// with the saved bond and does not show a pairing request. A phone that is
  /// not paired gets the pairing prompt and the panel shows the code. False
  /// when the controller did not accept it.
  Future<bool> secureLink() async {
    try {
      final hadBond = await _androidHasBond();
      if (hadBond) {
        LinkTrace.instance.ble('already paired; using the saved bond');
        try {
          await sendCommand('CFG STATUS', timeoutSec: _pairWriteTimeoutSec);
        } catch (e) {
          if (!isPairingRefused(e) || isStalePhoneBond(e)) rethrow;
          LinkTrace.instance.ble('saved pairing still held; retrying the write');
          await Future<void>.delayed(const Duration(milliseconds: 500));
          await sendCommand('CFG STATUS', timeoutSec: _pairWriteTimeoutSec);
        }
      } else {
        await _bondedWrite('CFG STATUS', anyFailure: false);
      }
      lastSecureLinkError = null;
      return true;
    } catch (e) {
      // iOS drops GATT while it stores the bond, then the next write is quiet.
      if (Platform.isIOS && isLinkDrop(e)) {
        LinkTrace.instance.ble(
          'iOS dropped the link while pairing; retrying the cook write',
        );
        await Future<void>.delayed(const Duration(milliseconds: 800));
        try {
          await sendCommand('CFG STATUS', timeoutSec: _pairWriteTimeoutSec);
          lastSecureLinkError = null;
          return true;
        } catch (e2) {
          lastSecureLinkError = e2;
          LinkTrace.instance.ble('secure link failed: $e2');
          return false;
        }
      }
      lastSecureLinkError = e;
      LinkTrace.instance.ble('secure link failed: $e');
      return false;
    }
  }

  /// Why the last [secureLink] failed. Null after a success.
  Object? lastSecureLinkError;

  /// What to tell the user when pairing did not finish.
  static String pairFailureMessage(Object? error, String statusText) {
    if (error != null && isStalePhoneBond(error)) {
      return 'This phone still has an old Bluetooth pairing for the controller. '
          'Open the phone\'s Bluetooth settings, forget CST1Pot, '
          'then tap the controller here again.';
    }
    if (statusText.contains('pair timeout')) {
      return 'Pairing timed out. Tap Allow on the panel and Pair on the phone '
          'within 30 seconds. Tap Scan and connect again.';
    }
    if (statusText.contains('pair denied') ||
        (error != null && isPairingRefused(error))) {
      return 'Pairing was not confirmed. Check that the code is the same on the '
          'panel and the phone, tap Allow on the panel and Pair on the phone. '
          'Tap Scan and connect again.';
    }
    if (error != null) {
      return 'Bluetooth pairing did not finish ($error). Tap Scan and connect again.';
    }
    return pairCodeSetupFailureMessage(statusText);
  }

  Future<void> refreshStatus() async {
    await sendCommand('CFG STATUS');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await readStatusFromCharacteristic();
  }

  static final RegExp _unitSuffix = RegExp(
    r'BLE:\s*unit suffix ([0-9a-fA-F]{5})',
    caseSensitive: false,
  );

  /// Five hex digits of STA MAC (`CFG UNIT_SUFFIX` or CST1Pot-XXXXX advert).
  Future<String?> fetchUnitMacSuffix5({String? bleAdvertName}) async {
    final fromAdvert = bleAdvertName == null
        ? null
        : SmokerHostname.macSuffix5FromAdvert(bleAdvertName);
    if (fromAdvert != null) return fromAdvert;
    await sendCommand('CFG UNIT_SUFFIX');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await readStatusFromCharacteristic();
    final m = _unitSuffix.firstMatch(_lastStatusText);
    return m?.group(1)?.toLowerCase();
  }

  /// Read status CSV without sending CFG STATUS (used while Wi-Fi scan must not be clobbered).
  Future<void> readStatusFromCharacteristic() async {
    if (!_mine) return;
    final s = _status;
    if (s == null) return;
    try {
      final data = await s.read();
      _dispatchStatus(utf8.decode(data, allowMalformed: true));
    } catch (_) {}
  }

  void _dispatchStatus(String csv) {
    final alert = CookAlert.parseLine(csv);
    if (alert != null) {
      onCookAlert?.call(alert);
      return;
    }
    final parsed = BleStatusCsv.tryParse(csv);
    if (parsed == null) return;
    _noteStatus(parsed);
    LinkTrace.instance.bleStatus(parsed.statusMsg);
    if (csv.split(',').length >= 15) {
      onStatusCsv?.call(csv);
    }
  }

  static int? parsePairCode(String statusText) {
    final m = RegExp(
      r'(?:pair code|offline pair code) (\d{6})(?!\d)',
      caseSensitive: false,
    ).firstMatch(statusText);
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  /// User-facing hint when [readPairCode] did not yield a code during setup.
  static String pairCodeSetupFailureMessage(String statusText) {
    final t = statusText.trim();
    if (t.contains('panel offline')) {
      return 'Radio cannot reach the panel (UART link). Power-cycle the controller '
          'or reseat the C5/S3 link, then tap Scan and try again.';
    }
    if (isPairedStatus(t)) {
      return 'Controller still reports paired over Bluetooth. Use Settings factory '
          'reset on the panel or phone, then scan again.';
    }
    if (t.contains('pair timeout')) {
      return 'Pairing code expired on the controller. Tap Scan and connect again.';
    }
    if (t.isEmpty) {
      return 'No pairing code from the controller. Check the panel link and try again.';
    }
    return 'No pairing code from the controller ($t). Check the panel link and try again.';
  }

  static bool isPairedStatus(String statusText) {
    return GrillBleTrust.isPairedLine(statusText);
  }

  /// Panel Allow may advance the setup step before the phone reads `BLE: paired`.
  /// iOS also drops GATT briefly after Allow; step echo (~S2) survives on readback.
  static bool pairingConfirmed(String statusText, String controllerStep) {
    if (isPairedStatus(statusText)) return true;
    switch (controllerStep.trim()) {
      case PanelSetupStep.waitingForName:
      case PanelSetupStep.onlineAccount:
      case PanelSetupStep.onlineAccessSaved:
      case PanelSetupStep.discoveringWifiNetworks:
      case PanelSetupStep.chooseWifiOnPhone:
      case PanelSetupStep.connectingToWifi:
        return true;
      default:
        return false;
    }
  }

  bool get _pairingConfirmed =>
      pairingConfirmed(_lastStatusText, _lastStep);

  /// Ask the grill to refresh status_msg, then read the status characteristic.
  ///
  /// Retries while the controller Wi-Fi scan clobbers CSV field 15 (fixed on firmware
  /// 0.0.71+; retry still helps on older images).
  Future<GrillBleTrustState> fetchGrillBleTrust({int attempts = 6}) async {
    var last = GrillBleTrustState.unknown;
    for (var i = 0; i < attempts; i++) {
      await refreshStatus();
      last = GrillBleTrust.parse(_lastStatusText);
      if (last != GrillBleTrustState.unknown) {
        return last;
      }
      final scanning = isSmokerWifiScanning(_lastStatusText);
      final nets = parseSmokerWifiNets(_lastStatusText);
      if (scanning || (nets != null && nets.isNotEmpty)) {
        await Future<void>.delayed(const Duration(milliseconds: 450));
        continue;
      }
      if (i + 1 < attempts) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    return GrillBleTrust.parse(_lastStatusText);
  }

  Future<bool> fetchPairedFromGrill({int attempts = 6}) async {
    final trust = await fetchGrillBleTrust(attempts: attempts);
    return trust == GrillBleTrustState.paired;
  }

  static String? parseSecretLine(String line, String expectKey) {
    final t = line.trim();
    if (!t.startsWith('$expectKey=')) return null;
    return t.substring(expectKey.length + 1);
  }

  Future<String> _pollBleSecret(String expectKey, String command) async {
    _lastSecretLine = '';
    await sendCommand(command);
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (_secrets != null) {
        try {
          final raw = await _secrets!.read();
          _lastSecretLine = utf8.decode(raw, allowMalformed: true).trim();
        } catch (_) {}
      }
      final value = parseSecretLine(_lastSecretLine, expectKey);
      if (value != null && value.isNotEmpty) return value;
    }
    throw StateError(
      'Controller did not send $expectKey over Bluetooth. '
      'Tap Allow on the panel and stay connected.',
    );
  }

  /// 16-byte hex secret created on the controller. Requires a paired link.
  Future<String> queryEnrollSecret() {
    return _pollBleSecret('ENROLL_SECRET', 'CFG ENROLL_SECRET');
  }

  /// HMAC of [nonceHex] using the controller secret. Requires a paired link.
  Future<String> queryEnrollProof(String nonceHex) {
    return _pollBleSecret('ENROLL_PROOF', 'CFG ENROLL_PROOF $nonceHex');
  }

  /// On-grill LAN MQTT login (per-device NVS). Requires a paired link.
  Future<({String user, String pass})> queryLocalMqttCreds() async {
    final user = await _pollBleSecret('LOCAL_MQTT_USER', 'CFG LOCAL_MQTT_USER');
    final pass = await _pollBleSecret('LOCAL_MQTT_PASS', 'CFG LOCAL_MQTT_PASS');
    return (user: user, pass: pass);
  }

  static const _smokerWifiNetsPrefix = 'BLE: wifi nets ';

  /// Parses controller 2.4 GHz scan from status_msg (last CSV field).
  static List<String>? parseSmokerWifiNets(String statusText) {
    final t = statusText.trim();
    if (!t.startsWith(_smokerWifiNetsPrefix)) {
      return null;
    }
    final rest = t.substring(_smokerWifiNetsPrefix.length).trim();
    if (rest.isEmpty || rest == '--') {
      return const [];
    }
    return rest
        .split('|')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static bool isSmokerWifiScanning(String statusText) {
    return statusText.contains('BLE: wifi scanning');
  }

  static bool isSmokerWifiScanFailed(String statusText) {
    return statusText.contains('BLE: wifi scan failed');
  }

  void clearSmokerWifiScanCache() {
    _lastWifiNetsStatusMsg = '';
  }

  /// Ask the ESP32 to scan 2.4 GHz Wi-Fi and return SSIDs the controller can join.
  ///
  /// Firmware retries empty scans inside the scan task; empty list is `BLE: wifi nets --`.
  Future<List<String>> scanSmokerWifiNetworks({
    Duration timeout = const Duration(seconds: 60),
    bool forceRescan = false,
  }) async {
    await ensureProvisionConnection();
    if (forceRescan) {
      clearSmokerWifiScanCache();
      await acknowledgeStep(
        PanelSetupStep.discoveringWifiNetworks,
        timeout: const Duration(seconds: 10),
      );
    } else {
      await readStatusFromCharacteristic();
      if (_lastStep == PanelSetupStep.chooseWifiOnPhone) {
        final existing = parseSmokerWifiNets(_lastStatusText) ??
            parseSmokerWifiNets(_lastWifiNetsStatusMsg);
        if (existing != null) {
          return existing;
        }
      }
    }

    final attemptStarted = DateTime.now();
    final deadline = DateTime.now().add(timeout);
    await sendCommand('CFG WIFI_SCAN');
    var sawScanning = false;
    var polls = 0;
    while (DateTime.now().isBefore(deadline)) {
      if (!_mine) throw _notOwner();
      await _reconnectProvisionLinkIfDown();
      polls++;
      if (polls % 4 == 0) {
        try {
          await sendCommand('CFG STATUS');
          await Future<void>.delayed(const Duration(milliseconds: 90));
        } catch (_) {}
      } else {
        await readStatusFromCharacteristic();
      }
      if (isSmokerWifiScanning(_lastStatusText) ||
          _lastStep == PanelSetupStep.discoveringWifiNetworks) {
        sawScanning = true;
      }
      if (isSmokerWifiScanFailed(_lastStatusText)) {
        final elapsed = DateTime.now().difference(attemptStarted);
        if (!sawScanning && elapsed < const Duration(milliseconds: 1500)) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          continue;
        }
        throw StateError(
          'Controller Wi-Fi scan failed. Stay near the controller and try again.',
        );
      }
      if (_lastStep == PanelSetupStep.chooseWifiOnPhone) {
        final nets = parseSmokerWifiNets(_lastStatusText) ??
            parseSmokerWifiNets(_lastWifiNetsStatusMsg);
        if (nets != null && (sawScanning || !forceRescan)) {
          return nets;
        }
      }
      final nets = parseSmokerWifiNets(_lastStatusText) ??
          parseSmokerWifiNets(_lastWifiNetsStatusMsg);
      if (nets != null && sawScanning) {
        return nets;
      }
      if (nets != null && !sawScanning && !forceRescan) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        continue;
      }
      if (isSmokerWifiScanning(_lastStatusText)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    throw StateError('Timed out waiting for controller Wi-Fi scan.');
  }

  /// The 6-digit code to show, or [pairCodeNotNeeded] when this phone is
  /// already paired and the controller accepted it without a code.
  Future<int> readPairCode({
    Duration timeout = const Duration(seconds: 45),
    bool requestPairing = true,
  }) async {
    if (!requestPairing && !_pairWritePending && isPairedStatus(_lastStatusText)) {
      return pairCodeNotNeeded;
    }
    if (requestPairing) {
      await this.requestPairing();
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!_mine) throw _notOwner();
      await _reconnectProvisionLinkIfDown();
      // Reads only. A second write would wait behind the pairing write.
      await readStatusFromCharacteristic();
      final code = parsePairCode(_lastStatusText);
      if (code != null) return code;
      if (_pairWriteDone) {
        final err = _pairWriteError;
        if (err != null) {
          throw StateError(pairFailureMessage(err, _lastStatusText));
        }
        return pairCodeNotNeeded;
      }
      if (_pairWrite == null && isPairedStatus(_lastStatusText)) {
        return pairCodeNotNeeded;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    throw StateError(
      'Timed out waiting for pairing code from controller. Last status: $_lastStatusText',
    );
  }

  Future<void> waitUntilPaired({
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final deadline = DateTime.now().add(timeout);
    var polls = 0;
    while (DateTime.now().isBefore(deadline)) {
      if (!_mine) throw _notOwner();
      final pairErr = _pairWriteError;
      if (_pairWriteDone && pairErr != null) {
        try {
          await readStatusFromCharacteristic();
        } catch (_) {}
        throw StateError(pairFailureMessage(pairErr, _lastStatusText));
      }
      if (!_pairWritePending && _pairingConfirmed) return;
      if (!isConnected) {
        try {
          await ensureProvisionConnection(
            timeout: const Duration(seconds: 12),
          );
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 450));
          continue;
        }
      }
      try {
        await readStatusFromCharacteristic();
      } catch (_) {}
      if (_pairWritePending) {
        // The controller answers the pairing write once Allow and Pair are
        // both done. Until then only read; a write would queue behind it.
        await Future<void>.delayed(const Duration(milliseconds: 450));
        continue;
      }
      if (_pairingConfirmed) return;
      polls++;
      if (polls % 2 == 0) {
        try {
          await refreshStatus();
        } on StateError catch (e) {
          if (!e.message.startsWith('Not connected')) rethrow;
        }
        if (_pairingConfirmed) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    throw StateError(
      'Pairing not confirmed on controller (tap Allow on the panel).',
    );
  }
}
