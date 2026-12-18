import 'dart:async';

import 'app_setup_store.dart';
import 'controller_command_gate.dart';
import 'controller_lan_probe.dart';
import 'controller_profile.dart';
import 'controller_registry.dart';
import 'grill_mqtt.dart';
import 'lan_host.dart';
import 'phone_wifi_info.dart';

/// Read each controller's NVS name and device_id from home-LAN `cst/live`.
abstract final class ControllerLanDisplayName {
  static Future<({String? deviceId, String? displayName})?> probeLiveAtBroker({
    required String deviceId,
    required String brokerIp,
    String? profileLanHost,
  }) async {
    final creds = await AppSetupStore.loadLocalMqttCreds(deviceId);
    final completer = Completer<({String? deviceId, String? displayName})?>();
    final mqtt = GrillMqtt(
      onLive: (j) {
        if (completer.isCompleted) return;
        final liveId = j['device_id']?.toString().trim() ?? '';
        String? name;
        final raw = j['smoker_display_name'];
        if (raw is String && raw.trim().isNotEmpty) {
          name = raw.trim();
        }
        completer.complete((deviceId: liveId.isEmpty ? null : liveId, displayName: name));
      },
    );
    if (creds != null) {
      mqtt.setCredentials(creds.user, creds.pass);
    } else {
      mqtt.applyDefaultLanLogin();
    }
    mqtt.bindClientId('cst1pot-probe-${deviceId.hashCode.abs()}');
    try {
      await mqtt
          .connect(
            brokerIp,
            socketTimeout: const Duration(seconds: 4),
            connackTimeout: const Duration(seconds: 4),
          )
          .timeout(const Duration(seconds: 5));
      final cached = mqtt.live;
      if (cached != null) {
        mqtt.onLive(cached);
      }
      return await completer.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    } finally {
      await mqtt.close();
    }
  }

  static bool _liveMatchesProfile({
    required String profileDeviceId,
    required String liveDeviceId,
    String? profileLanHost,
  }) {
    if (ControllerCommandGate.matches(profileDeviceId, liveDeviceId)) {
      return true;
    }
    // The saved hostname counts only when it is this profile's own hostname.
    // A hostname left over from another controller must not let that
    // controller's name be saved here.
    final host = profileLanHost?.trim() ?? '';
    return host.isNotEmpty &&
        LanHost.deviceIdsMatch(host, profileDeviceId) &&
        LanHost.deviceIdsMatch(liveDeviceId, host);
  }

  /// Drop cached broker IPs that answer with another unit's device_id.
  static Future<void> healVerifiedBrokerIps({String? activeBrokerIp}) async {
    if (!await PhoneWifiInfo.hasLanWifiIpv4()) return;
    await ControllerRegistry.instance.ensureLoaded();
    for (var i = 0; i < ControllerRegistry.instance.profiles.length; i++) {
      final p = ControllerRegistry.instance.profiles[i];
      if (!p.phoneCanUseLocally()) continue;
      final ip = await _brokerIpForProfile(p);
      if (ip == null || ip.isEmpty) continue;
      final liveIp = activeBrokerIp?.trim() ?? '';
      if (liveIp.isNotEmpty &&
          ip == liveIp &&
          ControllerLanProbe.sessionOwns(ip)) {
        continue;
      }
      final probe = await probeLiveAtBroker(
        deviceId: p.deviceId,
        profileLanHost: p.lanHost,
        brokerIp: ip,
      );
      final liveId = probe?.deviceId?.trim() ?? '';
      if (liveId.isEmpty) continue;
      if (_liveMatchesProfile(
        profileDeviceId: p.deviceId,
        liveDeviceId: liveId,
        profileLanHost: p.lanHost,
      )) {
        continue;
      }
      await AppSetupStore.clearVerifiedLanIpForDevice(p.deviceId);
      await AppSetupStore.clearLastLanIpForDevice(p.deviceId);
      if (p.discoveredLanIp != null && p.discoveredLanIp!.trim().isNotEmpty) {
        await ControllerRegistry.instance.upsertProfile(
          p.copyWith(clearDiscoveredLanIp: true),
        );
      }
    }
  }

  static Future<void> refreshFromLanMqtt({
    String? activeBrokerIp,
    String? activeDeviceId,
    String? activeLiveDisplayName,
    String? activeLiveDeviceId,
  }) async {
    if (!await PhoneWifiInfo.hasLanWifiIpv4()) return;
    await ControllerRegistry.instance.ensureLoaded();
    await healVerifiedBrokerIps(activeBrokerIp: activeBrokerIp);
    final activeId = activeDeviceId?.trim() ?? '';
    final activeName = activeLiveDisplayName?.trim() ?? '';
    final activeLiveId = activeLiveDeviceId?.trim() ?? '';
    if (activeId.isNotEmpty &&
        activeName.isNotEmpty &&
        ControllerCommandGate.matches(activeId, activeLiveId) &&
        !LanHost.isHardwareIdLabel(activeName, activeId)) {
      await ControllerRegistry.instance.updateDisplayName(activeId, activeName);
    }
    final jobs = <Future<void>>[];
    for (final p in ControllerRegistry.instance.profiles) {
      if (!p.phoneCanUseLocally()) continue;
      jobs.add(() async {
        final ip = await _brokerIpForProfile(p);
        if (ip == null || ip.isEmpty) return;
        final liveIp = activeBrokerIp?.trim() ?? '';
        if (liveIp.isNotEmpty &&
            ip == liveIp &&
            ControllerLanProbe.sessionOwns(ip)) {
          return;
        }
        final probe = await probeLiveAtBroker(
          deviceId: p.deviceId,
          profileLanHost: p.lanHost,
          brokerIp: ip,
        );
        final liveId = probe?.deviceId?.trim() ?? '';
        final name = probe?.displayName?.trim() ?? '';
        if (liveId.isEmpty ||
            !_liveMatchesProfile(
              profileDeviceId: p.deviceId,
              liveDeviceId: liveId,
              profileLanHost: p.lanHost,
            )) {
          return;
        }
        if (name.isEmpty || LanHost.isHardwareIdLabel(name, p.deviceId)) return;
        await ControllerRegistry.instance.updateDisplayName(p.deviceId, name);
      }());
    }
    if (jobs.isNotEmpty) {
      await Future.wait(jobs);
    }
  }

  static Future<String?> _brokerIpForProfile(ControllerProfile p) async {
    final manual = p.manualLanIp?.trim() ?? '';
    if (LanHost.isIpv4(manual)) return manual;
    final cached = p.discoveredLanIp?.trim() ?? '';
    if (LanHost.isIpv4(cached)) return cached;
    final verified = await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId);
    if (verified != null && LanHost.isIpv4(verified)) return verified;
    final stored = await AppSetupStore.loadLastLanIpForDevice(p.deviceId);
    if (stored != null && LanHost.isIpv4(stored)) return stored;
    return null;
  }
}