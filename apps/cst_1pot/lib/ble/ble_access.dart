import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_setup_store.dart';
import '../phone_wifi_info.dart';

const MethodChannel _bleRadioChannel = MethodChannel(
  'com.chainsmoker.cst1pot/ble_radio',
);

/// Cook link owns the GATT client. [wifiUp] is the new radio state.
/// [bleRadioReady] is true only after this phone's Bluetooth radio is on
/// for a Wi-Fi-down handoff. Wi-Fi coming back does not drop that link;
/// the cook path moves to Wi-Fi and the standby GATT stays up.
typedef IosWifiCookHandoff = Future<void> Function(
  bool wifiUp,
  bool bleRadioReady,
);

IosWifiCookHandoff? _iosWifiHandoff;
StreamSubscription<PhoneWifiEvent>? _iosWifiSub;
bool? _lastIosWifiUp;
int _iosWifiGen = 0;

/// Android will not show the Bluetooth enable dialog while the shade is open.
bool _androidBlePromptPending = false;
_AndroidWifiBleResume? _androidResume;
Timer? _androidWifiPoll;

class _AndroidWifiBleResume with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_androidBlePromptPending) return;
    unawaited(_finishAndroidBlePrompt());
  }
}

void _ensureAndroidResumeWatch() {
  if (!Platform.isAndroid || _androidResume != null) return;
  final watch = _AndroidWifiBleResume();
  _androidResume = watch;
  WidgetsBinding.instance.addObserver(watch);
}

/// Watch iOS or Android Wi-Fi for the life of the process. Bluetooth runs
/// only when Bluetooth when Wi-Fi is down is on and the Wi-Fi path has gone down.
void bindIosWifiForCookBle(IosWifiCookHandoff handoff) {
  _iosWifiHandoff = handoff;
  if (!Platform.isIOS && !Platform.isAndroid) return;
  if (Platform.isAndroid) {
    _ensureAndroidResumeWatch();
    _androidWifiPoll ??= Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pollAndroidWifi());
    });
  }
  _iosWifiSub ??= PhoneWifiInfo.iosWifiEvents.listen((event) {
    unawaited(_onIosWifiForCook(event));
  });
}

/// The Wi-Fi broadcast can be missed while the shade is open. A direct
/// radio read still moves the cook path.
Future<void> _pollAndroidWifi() async {
  final up = await PhoneWifiInfo.readLanWifiUp();
  if (up == null || _lastIosWifiUp == up) return;
  await _onIosWifiForCook(PhoneWifiEvent(up, null));
}

Future<void> _onIosWifiForCook(PhoneWifiEvent event) async {
  if (_lastIosWifiUp == event.up) return;
  _lastIosWifiUp = event.up;
  final gen = ++_iosWifiGen;
  var radioReady = false;
  if (event.up) {
    _androidBlePromptPending = false;
  } else if (await AppSetupStore.loadUseBleForLocal()) {
    final resumed = !Platform.isAndroid ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!resumed) {
      // The notification shade is open. The enable dialog cannot appear yet.
      _androidBlePromptPending = true;
      _ensureAndroidResumeWatch();
    } else {
      radioReady = await waitForPhoneBluetoothRadio();
      if (!radioReady) radioReady = await bleAdapterIsOn();
      _androidBlePromptPending = Platform.isAndroid && !radioReady;
      if (_androidBlePromptPending) _ensureAndroidResumeWatch();
    }
  }
  if (gen != _iosWifiGen) return;
  await _iosWifiHandoff?.call(event.up, radioReady);
}

Future<void> _finishAndroidBlePrompt() async {
  if (!_androidBlePromptPending) return;
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  if (!await AppSetupStore.loadUseBleForLocal()) {
    _androidBlePromptPending = false;
    return;
  }
  var ready = await waitForPhoneBluetoothRadio();
  if (!ready) ready = await bleAdapterIsOn();
  if (ready) _androidBlePromptPending = false;
  await _iosWifiHandoff?.call(false, ready);
}

/// Turn the phone Bluetooth radio on. Android enables it. iOS shows the
/// system alert that turns it on. Call when Bluetooth when Wi-Fi is down is switched on.
Future<void> bringUpPhoneBluetoothRadio() async {
  if (Platform.isAndroid) {
    final connect = await Permission.bluetoothConnect.status;
    if (!connect.isGranted) {
      await Permission.bluetoothConnect.request();
    }
    final scan = await Permission.bluetoothScan.status;
    if (!scan.isGranted) {
      await Permission.bluetoothScan.request();
    }
    await PhoneWifiInfo.promptAndroidBluetooth();
    return;
  }
  if (Platform.isIOS) {
    try {
      await _bleRadioChannel.invokeMethod<void>('promptPowerOn');
    } catch (_) {}
  }
}

/// Radio on, then wait until the adapter reports on. The iOS alert is the
/// only switch Apple allows, so this waits for that answer.
Future<bool> waitForPhoneBluetoothRadio({
  Duration timeout = const Duration(seconds: 20),
}) async {
  await bringUpPhoneBluetoothRadio();
  if (await FlutterBluePlus.isSupported == false) return false;
  try {
    final state = await FlutterBluePlus.adapterState
        .where(
          (s) =>
              s == BluetoothAdapterState.on ||
              s == BluetoothAdapterState.unauthorized ||
              s == BluetoothAdapterState.unavailable,
        )
        .first
        .timeout(timeout);
    return state == BluetoothAdapterState.on;
  } catch (_) {
    return false;
  }
}

/// iOS permission_handler needs PERMISSION_BLUETOOTH in Podfile (see ios/Podfile).
Future<void> _ensureBlePermissions() async {
  if (Platform.isIOS) {
    var status = await Permission.bluetooth.status;
    if (!status.isGranted) {
      status = await Permission.bluetooth.request();
    }
    if (status.isPermanentlyDenied) {
      throw StateError('Open iPhone Settings > Chain Smoker and allow Bluetooth.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 600));
    return;
  }
  if (Platform.isAndroid) {
    await Permission.bluetoothScan.request();
    await Permission.bluetoothConnect.request();
    await Permission.locationWhenInUse.request();
    try {
      await Permission.nearbyWifiDevices.request();
    } catch (_) {}
    try {
      await FlutterBluePlus.turnOn();
    } catch (_) {}
  }
}

/// Wake CoreBluetooth on iOS (adapter often reads "off" until a scan is attempted).
/// [abandoned] turns true when the caller no longer owns Bluetooth; the wake
/// scan is then left alone so it cannot stop the new owner's scan.
Future<void> _primeBleStack(bool Function()? abandoned) async {
  try {
    await FlutterBluePlus.adapterState.first.timeout(
      const Duration(seconds: 3),
    );
  } on TimeoutException {
    // iOS integration_test: adapter stream can stall; startScan still works.
  } catch (_) {}
  if (!Platform.isIOS) return;
  if (abandoned?.call() == true) return;
  try {
    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (abandoned?.call() == true) return;
    await FlutterBluePlus.stopScan();
  } catch (_) {}
}

Future<bool> _waitForAdapterOn(Duration timeout) async {
  try {
    final state = await FlutterBluePlus.adapterState
        .where(
          (s) =>
              s == BluetoothAdapterState.on ||
              s == BluetoothAdapterState.unauthorized ||
              s == BluetoothAdapterState.unavailable,
        )
        .first
        .timeout(timeout, onTimeout: () => BluetoothAdapterState.unknown);
    if (state == BluetoothAdapterState.unauthorized) {
      if (Platform.isAndroid) {
        throw StateError(
          'Open Settings > Apps > Chain Smoker and allow Bluetooth.',
        );
      }
      throw StateError('Open iPhone Settings > Chain Smoker and allow Bluetooth.');
    }
    if (state == BluetoothAdapterState.unavailable) {
      throw StateError('Bluetooth is not available on this device.');
    }
    return state == BluetoothAdapterState.on;
  } catch (e) {
    if (e is StateError) rethrow;
    return false;
  }
}

/// True when the system Bluetooth radio is on (not whether this app is connected).
Future<bool> bleAdapterIsOn() async {
  if (await FlutterBluePlus.isSupported == false) return false;
  try {
    final state = await FlutterBluePlus.adapterState.first.timeout(
      const Duration(milliseconds: 800),
      onTimeout: () => BluetoothAdapterState.unknown,
    );
    if (state == BluetoothAdapterState.on) return true;
    // iOS stays unknown until something starts a scan. That is not radio off.
    if (Platform.isIOS && state == BluetoothAdapterState.unknown) return true;
    return false;
  } catch (_) {
    return Platform.isIOS;
  }
}

/// Prepare for scan/connect. Does not fail when iOS briefly reports adapter off.
Future<void> ensureBleReady({bool Function()? abandoned}) async {
  if (await FlutterBluePlus.isSupported == false) {
    throw StateError('Bluetooth is not supported on this device.');
  }
  await _ensureBlePermissions();
  await _primeBleStack(abandoned);
  final on = await _waitForAdapterOn(const Duration(seconds: 15));
  if (!on && Platform.isIOS) {
    // iOS: proceed — startScan often works even when adapterState was off/unknown.
    await _primeBleStack(abandoned);
    return;
  }
  if (!on && Platform.isAndroid) {
    await _waitForAdapterOn(const Duration(seconds: 8));
  }
}
