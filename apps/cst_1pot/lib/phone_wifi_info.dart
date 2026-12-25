import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wifi_scan/wifi_scan.dart';

/// One phone Wi-Fi watch event. [up] is the radio path, not a leftover address.
class PhoneWifiEvent {
  const PhoneWifiEvent(this.up, this.ssid);

  final bool up;
  final String? ssid;
}

/// Current Wi-Fi SSID from the phone (password is not available on iOS).
class PhoneWifiInfo {
  static const MethodChannel _wifiChannel = MethodChannel(
    'com.chainsmoker.cst1pot/wifi',
  );
  static const EventChannel _wifiEvents = EventChannel(
    'com.chainsmoker.cst_1pot/wifi_events',
  );

  /// Latest iOS or Android watch result. Null until the monitor has reported.
  static bool? phoneWifiUp;

  static Stream<PhoneWifiEvent>? _phoneWifiEvents;

  /// Continuous Wi-Fi up/down (and SSID) events from iOS or Android.
  static Stream<PhoneWifiEvent> get iosWifiEvents {
    if (!Platform.isIOS && !Platform.isAndroid) {
      return const Stream<PhoneWifiEvent>.empty();
    }
    _phoneWifiEvents ??= _wifiEvents.receiveBroadcastStream().map((raw) {
      final map = Map<Object?, Object?>.from(raw as Map);
      final up = map['up'] == true;
      final ssidRaw = map['ssid'];
      final ssid = ssidRaw is String && ssidRaw.isNotEmpty ? ssidRaw : null;
      phoneWifiUp = up;
      return PhoneWifiEvent(up, ssid);
    }).asBroadcastStream();
    return _phoneWifiEvents!;
  }

  static Future<String?> _currentSsidIosNative() async {
    if (!Platform.isIOS) return null;
    try {
      final raw = await _wifiChannel.invokeMethod<String>('currentSsid');
      return normalizeSsid(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<({bool granted, bool justGranted})>
  ensureLocationForSsid() async {
    if (!Platform.isIOS && !Platform.isAndroid) {
      return (granted: false, justGranted: false);
    }
    final was = await Permission.locationWhenInUse.status;
    var loc = was;
    if (!loc.isGranted) {
      loc = await Permission.locationWhenInUse.request();
    }
    final granted = loc.isGranted;
    final justGranted = granted && !was.isGranted;
    if (granted && justGranted) {
      // iOS needs time after the allow sheet before SSID APIs respond.
      await Future<void>.delayed(const Duration(milliseconds: 1200));
    } else if (granted) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return (granted: granted, justGranted: justGranted);
  }

  static Future<String?> currentSsid({
    int attempts = 10,
    bool justGrantedLocation = false,
    bool allowScanFallback = true,
  }) async {
    if (!Platform.isIOS && !Platform.isAndroid) {
      return null;
    }
    final loc = await ensureLocationForSsid();
    if (!loc.granted) {
      return null;
    }
    final info = NetworkInfo();
    final extra = justGrantedLocation || loc.justGranted ? 3 : 0;
    for (var i = 0; i < attempts + extra; i++) {
      if (Platform.isIOS) {
        final native = await _currentSsidIosNative();
        if (native != null) {
          return native;
        }
      }
      final raw = await info.getWifiName();
      final ssid = normalizeSsid(raw);
      if (ssid != null) {
        return ssid;
      }
      if (i < attempts + extra - 1) {
        await Future<void>.delayed(Duration(milliseconds: 500 + i * 100));
      }
    }
    if (!allowScanFallback) return null;
    return await _currentSsidFromScan();
  }

  /// Joined Wi-Fi name. A scan of nearby access points is not the joined network.
  /// iOS does not expose the password.
  static Future<({String? ssid, bool locationDenied})> joinedNetwork() async {
    if (!Platform.isIOS && !Platform.isAndroid) {
      return (ssid: null, locationDenied: false);
    }
    final loc = await ensureLocationForSsid();
    if (!loc.granted) {
      return (ssid: null, locationDenied: true);
    }
    final ssid = await currentSsid(
      justGrantedLocation: loc.justGranted,
      allowScanFallback: false,
    );
    return (ssid: ssid, locationDenied: false);
  }

  static Future<String?> _currentSsidFromScan() async {
    if (!Platform.isIOS && !Platform.isAndroid) {
      return null;
    }
    try {
      final can = await WiFiScan.instance.canGetScannedResults();
      if (can != CanGetScannedResults.yes) {
        return null;
      }
      await WiFiScan.instance.startScan();
      await Future<void>.delayed(const Duration(seconds: 2));
      final results = await WiFiScan.instance.getScannedResults();
      if (results.isEmpty) {
        return null;
      }
      results.sort((a, b) => b.level.compareTo(a.level));
      for (final ap in results) {
        final n = normalizeSsid(ap.ssid);
        if (n != null) {
          return n;
        }
      }
    } catch (_) {
      // Fall through — caller may use last saved SSID.
    }
    return null;
  }

  static bool _isPrivateLanIpv4(String address) {
    final parts = address.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]) ?? -1;
    final b = int.tryParse(parts[1]) ?? -1;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }

  static bool _skipIfaceForLanWifi(String name) {
    final n = name.toLowerCase();
    if (n == 'lo' || n == 'dummy0' || n == 'tun0' || n.startsWith('utun')) {
      return true;
    }
    if (n.startsWith('rmnet') ||
        n.startsWith('ccmni') ||
        n.startsWith('pdp') ||
        n.startsWith('v4-rmnet')) {
      return true;
    }
    if (Platform.isIOS && n != 'en0' && !n.startsWith('en')) {
      return true;
    }
    return false;
  }

  /// Live radio check. Does not use the cached watch value.
  static Future<bool?> readLanWifiUp() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    try {
      return await _wifiChannel.invokeMethod<bool>('lanWifiUp');
    } catch (_) {
      return null;
    }
  }

  /// Shows Android's Bluetooth enable dialog, or holds it until the app is
  /// on screen again.
  static Future<void> promptAndroidBluetooth() async {
    if (!Platform.isAndroid) return;
    try {
      await _wifiChannel.invokeMethod<void>('promptBluetoothOn');
    } catch (_) {}
  }

  /// Lets the next Bluetooth enable dialog appear after the user turns the
  /// Bluetooth switch on, or starts a Wi-Fi change that needs Bluetooth.
  static Future<void> resetAndroidBluetoothPrompt() async {
    if (!Platform.isAndroid) return;
    try {
      await _wifiChannel.invokeMethod<void>('resetBluetoothPrompt');
    } catch (_) {}
  }

  /// False when Wi-Fi is off (cellular-only does not count).
  ///
  /// Android keeps the last wlan0 address, and iOS can keep en0, after the
  /// radio is switched off. An interface walk then still looks like home Wi-Fi
  /// and the cook path never moves to Bluetooth. The radio is checked instead.
  static Future<bool> hasLanWifiIpv4() async {
    if ((Platform.isIOS || Platform.isAndroid) && phoneWifiUp != null) {
      return phoneWifiUp!;
    }
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final up = await _wifiChannel.invokeMethod<bool>('lanWifiUp');
        if (up != null) return up;
      } catch (_) {}
    }
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in ifaces) {
        if (_skipIfaceForLanWifi(iface.name)) continue;
        for (final addr in iface.addresses) {
          final address = addr.address.trim();
          if (address.isEmpty || address.startsWith('127.')) continue;
          if (address.startsWith('169.254.')) continue;
          if (!_isPrivateLanIpv4(address)) continue;
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static String? normalizeSsid(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    var ssid = raw.trim();
    if (ssid.startsWith('"') && ssid.endsWith('"') && ssid.length >= 2) {
      ssid = ssid.substring(1, ssid.length - 1);
    }
    if (ssid.isEmpty ||
        ssid == '<unknown ssid>' ||
        ssid == 'WLAN' ||
        ssid == '0x' ||
        ssid == 'null') {
      return null;
    }
    return ssid;
  }
}
