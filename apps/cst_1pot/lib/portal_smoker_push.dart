import 'app_setup_store.dart';
import 'ble/ble_provision_client.dart';
import 'controller_registry.dart';
import 'grill_mqtt.dart';
import 'grill_mqtt_config.dart';
import 'lan_host.dart';
import 'link_trace.dart';
import 'onboarding_step.dart';

/// Push Online portal cloud-MQTT creds to the grill. Home Wi-Fi first, BLE fallback.
abstract final class PortalSmokerPush {
  /// LAN-only quick push after portal API success (no 25s BLE scan when away from home).
  static const signInPush = PortalPushOptions(
    lanSocketTimeout: Duration(seconds: 6),
    lanConnackTimeout: Duration(seconds: 6),
    bleFallback: true,
  );

  /// Full push from Settings (Wi-Fi then BLE).
  static const resendPush = PortalPushOptions(
    lanSocketTimeout: Duration(seconds: 8),
    lanConnackTimeout: Duration(seconds: 8),
    bleFallback: true,
  );

  /// First-run before Wi-Fi: phone is still on paired BLE; skip LAN attempts.
  static const onboardingPreWifiPush = PortalPushOptions(
    lanSocketTimeout: Duration(seconds: 1),
    lanConnackTimeout: Duration(seconds: 1),
    bleFallback: true,
    bleOnly: true,
  );

  static Map<String, dynamic> credsToCmdFields(Map<String, dynamic> creds) {
    return {
      'cloud_mqtt_broker': '${creds['mqtt_broker']}',
      'cloud_mqtt_port': creds['mqtt_port'] ?? 8884,
      'cloud_mqtt_user': '${creds['mqtt_username']}',
      'cloud_mqtt_pass': '${creds['mqtt_password']}',
      if ('${creds['email'] ?? ''}'.contains('@')) 'portal_email': '${creds['email']}',
      'cloud_mqtt_device_id': '${creds['mqtt_device_id']}',
      'cloud_mqtt_enable': true,
    };
  }

  static Future<void> pushCloudMqttCreds({
    required String unitHost,
    required Map<String, dynamic> creds,
    BleProvisionClient? ble,
    PortalPushOptions options = resendPush,
    String? preferredLanBroker,
    GrillMqtt? activeGrillMqtt,
    bool bleAlreadyConnected = false,
  }) async {
    if (activeGrillMqtt?.isConnected == true) {
      await activeGrillMqtt!.publishCmd(credsToCmdFields(creds));
      LinkTrace.instance.cloud('portal cloud creds -> controller (active LAN MQTT)');
      return;
    }

    if (options.bleOnly) {
      if (ble == null) {
        throw StateError('Bluetooth link required before Wi-Fi setup.');
      }
      await _pushOverBle(
        ble,
        creds,
        disconnectAfter: false,
        advanceOnlineAccessStep: true,
      );
      LinkTrace.instance.cloud('portal cloud creds -> controller (BLE pre-Wi-Fi)');
      return;
    }

    final deviceId =
        LanHost.normalizeDeviceId(unitHost) ??
        LanHost.stripLocalSuffix(unitHost).toLowerCase();
    if (!LanHost.looksLikeUnitHost(deviceId)) {
      throw StateError('Controller hostname unknown.');
    }

    Object? lastLanError;
    if (!LanHost.isSplitUnitHost(deviceId)) {
      final brokers = await _lanBrokerCandidates(
        deviceId,
        preferredLanBroker: preferredLanBroker,
      );
      for (final broker in brokers) {
        try {
          await _pushOverLanBroker(
            deviceId,
            broker,
            creds,
            socketTimeout: options.lanSocketTimeout,
            connackTimeout: options.lanConnackTimeout,
          );
          LinkTrace.instance.cloud(
            'portal cloud creds -> controller (Wi-Fi $broker)',
          );
          return;
        } catch (e) {
          lastLanError = e;
          LinkTrace.instance.cloud('portal cloud creds Wi-Fi push failed ($broker): $e');
        }
      }

      if (!options.bleFallback) {
        throw StateError(
          'Could not reach the controller on home Wi-Fi (${brokers.join(', ')}). '
          'Open Control on the same network first so the app learns the controller IP, then try again.',
        );
      }
    } else if (!options.bleFallback) {
      throw StateError(
        'Split controllers have no home MQTT broker. Connect over Bluetooth to send cloud credentials.',
      );
    }

    // Bluetooth is one shared link with one owner. A caller that holds it
    // passes its handle; this push never opens a second link of its own.
    if (ble == null) {
      throw StateError(
        'Could not reach the controller on Wi-Fi, and no Bluetooth link is open.',
      );
    }
    try {
      await _pushOverBle(
        ble,
        creds,
        disconnectAfter: !bleAlreadyConnected,
      );
      LinkTrace.instance.cloud(
        'portal cloud creds -> controller (BLE, Wi-Fi failed)',
      );
    } catch (bleError) {
      throw StateError(
        'Could not reach the controller on Wi-Fi. Bluetooth also failed: $bleError',
      );
    }
  }

  /// Same order as [EsphomeLink] cook path: saved IPv4, then mDNS hostname.
  static Future<List<String>> _lanBrokerCandidates(
    String deviceId, {
    String? preferredLanBroker,
  }) async {
    final out = <String>[];
    void add(String? raw) {
      if (raw == null) return;
      final t = raw.trim();
      if (t.isEmpty) return;
      if (LanHost.isIpv4(t)) {
        if (!out.contains(t)) out.add(t);
        return;
      }
      final host = LanHost.httpHost(t);
      if (host.isNotEmpty && !out.contains(host)) out.add(host);
    }

    add(preferredLanBroker);
    add(await AppSetupStore.loadVerifiedLanIpForDevice(deviceId));
    add(await AppSetupStore.loadLastLanIp());

    await ControllerRegistry.instance.ensureLoaded();
    for (final p in ControllerRegistry.instance.profiles) {
      if (!LanHost.deviceIdsMatch(p.deviceId, deviceId)) continue;
      add(p.discoveredLanIp);
      add(p.manualLanIp);
      add(p.lanHost);
      break;
    }

    add(deviceId);
    return out;
  }

  static Future<List<({String user, String pass})>> _lanLoginCandidates(
    String deviceId,
  ) async {
    final out = <({String user, String pass})>[];
    void add(String user, String pass) {
      final u = user.trim();
      if (u.isEmpty || pass.isEmpty) return;
      if (out.any((c) => c.user == u && c.pass == pass)) return;
      out.add((user: u, pass: pass));
    }
    if (GrillMqttConfig.useDefaultLanLogin) {
      add(GrillMqtt.lanUsername, GrillMqtt.lanPassword);
    }
    final stored = await AppSetupStore.loadLocalMqttCreds(deviceId);
    if (stored != null) add(stored.user, stored.pass);
    final any = await AppSetupStore.loadAnyLocalMqttCreds();
    if (any != null) add(any.user, any.pass);
    return out;
  }

  static Future<void> _pushOverLanBroker(
    String deviceId,
    String brokerHost,
    Map<String, dynamic> creds, {
    required Duration socketTimeout,
    required Duration connackTimeout,
  }) async {
    final logins = await _lanLoginCandidates(deviceId);
    if (logins.isEmpty) {
      throw StateError('LAN MQTT login missing for this controller.');
    }
    Object? lastErr;
    for (final login in logins) {
      final mqtt = GrillMqtt(
        onLive: (_) {},
        username: login.user,
        password: login.pass,
      );
      try {
        await mqtt.connect(
          brokerHost,
          socketTimeout: socketTimeout,
          connackTimeout: connackTimeout,
        );
        await mqtt.publishCmd(credsToCmdFields(creds));
        await mqtt.close();
        return;
      } catch (e) {
        lastErr = e;
        await mqtt.close();
      }
    }
    throw lastErr ?? StateError('MQTT connect failed');
  }

  static Future<void> _pushOverBle(
    BleProvisionClient ble,
    Map<String, dynamic> creds, {
    bool disconnectAfter = true,
    bool advanceOnlineAccessStep = false,
  }) async {
    if (!ble.isConnected) {
      await ble.ensureProvisionConnection(timeout: const Duration(seconds: 20));
    }
    await ble.sendCfg('MQTT_BROKER', '${creds['mqtt_broker']}');
    await ble.sendCfg('MQTT_PORT', '${creds['mqtt_port'] ?? 8884}');
    await ble.sendCfg('MQTT_USER', '${creds['mqtt_username']}');
    await ble.sendCfg('MQTT_PASS', '${creds['mqtt_password']}');
    await ble.sendCfg('MQTT_ID', '${creds['mqtt_device_id']}');
    await ble.sendCfg('MQTT_ENABLE', '1');
    if (advanceOnlineAccessStep) {
      await ble.sendCfg('SETUP_STEP', PanelSetupStep.onlineAccessSaved);
    }
    if (disconnectAfter) {
      await ble.disconnect();
    }
  }
}

class PortalPushOptions {
  const PortalPushOptions({
    required this.lanSocketTimeout,
    required this.lanConnackTimeout,
    required this.bleFallback,
    this.bleOnly = false,
  });

  final Duration lanSocketTimeout;
  final Duration lanConnackTimeout;
  final bool bleFallback;
  final bool bleOnly;
}
