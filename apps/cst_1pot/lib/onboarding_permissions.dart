import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

import 'app_setup_store.dart';
import 'tailscale_platform.dart';

/// Whether onboarding can skip the permissions primer.
Future<bool> onboardingPermissionsGranted() async {
  if (Platform.isIOS) {
    final bt = await Permission.bluetooth.status;
    final loc = await Permission.locationWhenInUse.status;
    final primer = await AppSetupStore.loadOnboardingPermissionsPrimerDone();
    return bt.isGranted && loc.isGranted && primer;
  }
  final scan = await Permission.bluetoothScan.status;
  final connect = await Permission.bluetoothConnect.status;
  final loc = await Permission.locationWhenInUse.status;
  final nearbyWifi = await _androidNearbyWifiStatus();
  return scan.isGranted &&
      connect.isGranted &&
      loc.isGranted &&
      nearbyWifi.isGranted;
}

Future<PermissionStatus> _androidNearbyWifiStatus() async {
  if (!Platform.isAndroid) return PermissionStatus.granted;
  try {
    return await Permission.nearbyWifiDevices.status;
  } catch (_) {
    return PermissionStatus.granted;
  }
}

/// Request Bluetooth (+ location on Android). Returns a user-facing error or null.
Future<String?> requestOnboardingPermissions() async {
  if (Platform.isIOS) {
    var bt = await Permission.bluetooth.status;
    if (!bt.isGranted) {
      bt = await Permission.bluetooth.request();
    }
    if (bt.isPermanentlyDenied) {
      return 'Open iPhone Settings > Chain Smoker and allow Bluetooth.';
    }
    if (!bt.isGranted) {
      return 'Bluetooth is required to find and configure your controller.';
    }
    var loc = await Permission.locationWhenInUse.status;
    if (!loc.isGranted) {
      loc = await Permission.locationWhenInUse.request();
    }
    if (loc.isPermanentlyDenied) {
      return 'Open Settings and allow Location while using the app.';
    }
    if (!loc.isGranted) {
      return 'Location is required to discover your controller over Bluetooth.';
    }
    await TailscalePlatform.primeLocalNetwork();
    await AppSetupStore.markOnboardingPermissionsPrimerDone();
    return null;
  }

  var scan = await Permission.bluetoothScan.status;
  if (!scan.isGranted) {
    scan = await Permission.bluetoothScan.request();
  }
  var connect = await Permission.bluetoothConnect.status;
  if (!connect.isGranted) {
    connect = await Permission.bluetoothConnect.request();
  }
  var loc = await Permission.locationWhenInUse.status;
  if (!loc.isGranted) {
    loc = await Permission.locationWhenInUse.request();
  }
  var nearbyWifi = await _androidNearbyWifiStatus();
  if (!nearbyWifi.isGranted) {
    try {
      nearbyWifi = await Permission.nearbyWifiDevices.request();
    } catch (_) {
      nearbyWifi = PermissionStatus.granted;
    }
  }
  if (scan.isPermanentlyDenied || connect.isPermanentlyDenied) {
    return 'Open Settings and allow Bluetooth for Chain Smoker.';
  }
  if (loc.isPermanentlyDenied) {
    return 'Open Settings and allow Location while using the app.';
  }
  if (!scan.isGranted || !connect.isGranted) {
    return 'Bluetooth is required to find and configure your controller.';
  }
  if (!loc.isGranted) {
    return 'Location is required to discover your controller over Bluetooth.';
  }
  if (!nearbyWifi.isGranted && !nearbyWifi.isLimited) {
    return 'Nearby Wi-Fi permission is required to find your controller on the network.';
  }
  return null;
}

/// Re-check before Bonjour / Wi-Fi smoker discovery (iOS Local Network prompt).
Future<bool> refreshOnboardingPermissionsForLanDiscovery() async {
  if (!Platform.isIOS) return true;
  if (!await onboardingPermissionsGranted()) return false;
  await TailscalePlatform.primeLocalNetwork();
  return true;
}
