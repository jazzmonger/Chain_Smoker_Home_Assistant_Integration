import 'dart:io';

import 'package:flutter/material.dart';

import 'lan_host.dart';
import 'models/device_state.dart';

/// Phone-side facts for Settings -> About (refreshed on open).
class AboutSnapshot {
  const AboutSnapshot({
    required this.memoryUsed,
    required this.platformLabel,
    required this.dartVersion,
    required this.screenLabel,
    required this.localeLabel,
  });

  final String memoryUsed;
  final String platformLabel;
  final String dartVersion;
  final String screenLabel;
  final String localeLabel;

  static const empty = AboutSnapshot(
    memoryUsed: '--',
    platformLabel: '--',
    dartVersion: '--',
    screenLabel: '--',
    localeLabel: '--',
  );
}

abstract final class AboutDiagnostics {
  static Future<AboutSnapshot> collect({
    required Size logicalSize,
    required String localeName,
  }) async {
    return AboutSnapshot(
      memoryUsed: _memoryLabel(),
      platformLabel: _platformLabel(),
      dartVersion: _shortDartVersion(Platform.version),
      screenLabel:
          '${logicalSize.width.toStringAsFixed(0)} x ${logicalSize.height.toStringAsFixed(0)}',
      localeLabel: localeName.isEmpty ? '--' : localeName,
    );
  }

  static String _memoryLabel() {
    try {
      final rss = ProcessInfo.currentRss;
      if (rss <= 0) return '--';
      final mb = rss / (1024 * 1024);
      if (mb < 1) {
        return '${(rss / 1024).toStringAsFixed(0)} KB';
      }
      return '${mb.toStringAsFixed(1)} MB';
    } catch (_) {
      return '--';
    }
  }

  static String _platformLabel() {
    try {
      return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    } catch (_) {
      return '--';
    }
  }

  static String _shortDartVersion(String raw) {
    final line = raw.split('\n').first.trim();
    if (line.length <= 72) return line;
    return '${line.substring(0, 69)}...';
  }

  static String yesNo(bool v) => v ? 'Yes' : 'No';

  static String smokerWifiNetwork(DeviceState s) {
    if (s.grillWifiStaUp == false) return '--';
    final ssid = s.wifiSsid.trim();
    final ip = s.wifiIp.trim();
    if (ssid.isNotEmpty && ip.isNotEmpty) return '$ssid · $ip';
    if (ssid.isNotEmpty) return ssid;
    if (ip.isNotEmpty) return ip;
    return '--';
  }

  static String smokerIp(DeviceState s) {
    if (s.grillWifiStaUp == false) return '--';
    if (s.wifiIp.isNotEmpty) return s.wifiIp;
    return '--';
  }

  /// Best hostname for About: grill report, else app saved connect host.
  static String smokerHostname(DeviceState s, {String savedConnectHost = ''}) {
    if (s.lanHostname.isNotEmpty) return s.lanHostname;
    final saved = savedConnectHost.trim();
    if (saved.isNotEmpty) return saved;
    return '--';
  }

  /// Hardware revision from live telemetry, with known 1-pot default when connected.
  static String controllerHardware(DeviceState s) {
    if (s.hwRevision.isNotEmpty) return s.hwRevision;
    if (s.connected && s.firmwareVersion.isNotEmpty) return '0.0.1b';
    return '--';
  }

  static String controllerDisplayName(DeviceState s, {String? profileName}) {
    final live = s.smokerDisplayName.trim();
    if (live.isNotEmpty && !LanHost.isHardwareIdLabel(live)) return live;
    final profile = profileName?.trim() ?? '';
    if (profile.isNotEmpty && !LanHost.isHardwareIdLabel(profile)) {
      return profile;
    }
    return '--';
  }
}
