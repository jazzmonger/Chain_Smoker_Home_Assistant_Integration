import 'package:cst_1pot/app_setup_store.dart';
import 'package:cst_1pot/ble/ble_provision_client.dart';
import 'package:cst_1pot/controller_registry.dart';
import 'package:cst_1pot/ble/cs1pot_ble_constants.dart';
import 'package:cst_1pot/esphome_link.dart';
import 'package:cst_1pot/lan_host.dart';
import 'package:cst_1pot/portal_api.dart';
import 'package:cst_1pot/portal_smoker_push.dart';
import 'package:cst_1pot/smoker_hostname.dart';
import 'package:cst_1pot/tailscale_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'integration_test_status.dart';

/// 25-cycle soak on a USB-connected iPhone: BLE pairing, portal login, Wi-Fi,
/// 60 s telemetry, Heat / Smoke / Off, then factory reset (phone vs panel).
///
/// Mac companion: `./scripts/cst-soak-25-iphone.sh` (USB bench auto-Allow + panel reset).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final iterations = int.tryParse(
        const String.fromEnvironment('CST_SOAK_ITERATIONS', defaultValue: '25'),
      ) ??
      25;
  final email = const String.fromEnvironment('CST_PORTAL_EMAIL');
  final portalPass = const String.fromEnvironment('CST_PORTAL_PASSWORD');
  final wifiSsid = const String.fromEnvironment('CST_WIFI_SSID', defaultValue: 'VS 2.4');
  final wifiPass = const String.fromEnvironment('CST_WIFI_PASS');
  final smokerName =
      const String.fromEnvironment('CST_SMOKER_NAME', defaultValue: 'Chainsmokers');
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';

  void log(String line) {
    // ignore: avoid_print
    print('SOAK:$line');
  }

  /// Radio UART id (`cst1pot-86a810`), not the portal display hostname.
  String? radioDeviceIdFromAdvert(String advert) {
    final six = RegExp(r'^CST1Pot-([0-9A-Fa-f]{6})$', caseSensitive: false)
        .firstMatch(advert.trim());
    if (six != null) {
      return 'cst1pot-${six.group(1)!.toLowerCase()}';
    }
    return null;
  }

  /// C5 radio mDNS id (`cst1pot-86a810.local`), not the portal display host.
  String? splitMdnsFromAdvert(String advert) {
    final six = RegExp(r'^CST1Pot-([0-9A-Fa-f]{6})$', caseSensitive: false).firstMatch(advert.trim());
    if (six != null) {
      return LanHost.withLocalSuffix('cst1pot-${six.group(1)!.toLowerCase()}');
    }
    return Cs1PotBle.lanHostFromAdvert(advert);
  }

  Future<String?> pickSsid(List<String> nets, String want) async {
    final norm = want.replaceAll(' ', '').toLowerCase();
    for (final n in nets) {
      if (n.replaceAll(' ', '').toLowerCase() == norm) return n;
    }
    for (final n in nets) {
      final l = n.toLowerCase();
      if (l.contains('vs') && l.contains('2.4')) return n;
    }
    return nets.isNotEmpty ? nets.first : null;
  }

  testWidgets('soak $iterations cycles (iPhone BLE + LAN)', (tester) async {
    if (skip) return;
    if (email.isEmpty || portalPass.isEmpty || wifiPass.isEmpty) {
      fail('Set CST_PORTAL_EMAIL, CST_PORTAL_PASSWORD, CST_WIFI_PASS via dart-define');
    }

    // Bluetooth has one owner. Each cycle claims it for setup and releases
    // it before the cook link takes over on Wi-Fi.
    var ble = BleProvisionClient.claimForSetup();
    final link = EsphomeLink();
    final portal = PortalApi();
    final failures = <String>[];

    Future<void> ui(String msg) async {
      await pumpIntegrationStatus(tester, msg);
    }

    Future<void> runCycle(int n) async {
      final tag = 'cycle=$n';
      try {
        await ui('Cycle $n — clear + BLE');
        await link.clearPhoneSetupForReprovision();
        await ble.releaseFromSetup();
        ble = BleProvisionClient.claimForSetup();
        await TailscalePlatform.primeLocalNetwork();

        final advert = await ble.scanAndConnect(timeout: const Duration(seconds: 30));
        log('ble_connected $tag name=$advert');

        await ble.requestPairing();
        if (!BleProvisionClient.isPairedStatus(ble.lastStatusText)) {
          await ble.readPairCode(
            timeout: const Duration(seconds: 60),
            requestPairing: false,
          );
          await ble.waitUntilPaired(timeout: const Duration(seconds: 120));
        } else {
          log('ble_already_paired $tag');
        }
        log('paired $tag');

        var mac5 = await ble.fetchUnitMacSuffix5(bleAdvertName: advert) ??
            SmokerHostname.macSuffix5FromAdvert(advert);
        if (mac5 == null || mac5.length != 5) {
          final m = RegExp(r'^CST1Pot-([0-9A-Fa-f]+)$', caseSensitive: false).firstMatch(advert.trim());
          final hex = m?.group(1)?.toLowerCase();
          if (hex != null && hex.length >= 5) {
            mac5 = hex.substring(0, 5);
          }
        }
        if (mac5 == null || mac5.length != 5) {
          throw StateError('Could not read 5-hex unit suffix from $advert');
        }
        final displayHost = SmokerHostname.buildLanDisplayHost(
          smokerLabel: smokerName,
          macSuffix5: mac5,
        );
        if (displayHost == null) {
          throw StateError('Could not build LAN host for $smokerName / $mac5');
        }
        final portalHost = LanHost.stripLocalSuffix(displayHost);

        await ble.sendCfg('SMOKER_NAME', smokerName);
        await ble.sendCfg('LAN_HOST', portalHost);
        await ble.sendCfg('MQTT_ID', portalHost);

        await ui('Cycle $n — portal');
        final creds = await portal.login(
          email: email,
          password: portalPass,
          hostname: portalHost,
          smokerAlias: smokerName,
          forceRebind: true,
        );
        Object? portalPushErr;
        for (var attempt = 0; attempt < 4; attempt++) {
          try {
            if (!ble.isConnected) {
              await ble.scanAndConnect(timeout: const Duration(seconds: 25));
              if (!BleProvisionClient.isPairedStatus(ble.lastStatusText)) {
                await ble.requestPairing();
                await ble.readPairCode(
                  timeout: const Duration(seconds: 45),
                  requestPairing: false,
                );
                await ble.waitUntilPaired(timeout: const Duration(seconds: 90));
              }
            }
            await PortalSmokerPush.pushCloudMqttCreds(
              unitHost: portalHost,
              creds: creds,
              ble: ble,
              options: PortalSmokerPush.onboardingPreWifiPush,
              bleAlreadyConnected: true,
            );
            portalPushErr = null;
            break;
          } catch (e) {
            portalPushErr = e;
            final t = e.toString().toLowerCase();
            if (!t.contains('disconnected') && !t.contains('fbp-code: 6')) {
              rethrow;
            }
            await ble.disconnect();
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }
        final pushFail = portalPushErr;
        if (pushFail != null) {
          Error.throwWithStackTrace(pushFail, StackTrace.current);
        }
        log('portal_ok $tag host=$portalHost');

        await ui('Cycle $n — Wi-Fi');
        var staIp = await ble.readBrokerIpv4();
        String ssid = wifiSsid;
        if (staIp == null && await ble.hasControllerStaIp()) {
          staIp = await ble.readBrokerIpv4();
        }
        if (staIp == null) {
          await ui('Cycle $n — Wi-Fi scan');
          final nets = await ble.scanSmokerWifiNetworks(
            timeout: const Duration(seconds: 35),
          );
          ssid = await pickSsid(nets, wifiSsid) ?? wifiSsid;
          await ble.sendCfg('WIFI_SSID', ssid);
          await ble.sendCfg('WIFI_PASS', wifiPass);
          await ble.applyWifi();
          staIp = await ble.waitForControllerLanIp(
            timeout: const Duration(seconds: 90),
          );
        } else {
          log('wifi_already_up $tag ip=$staIp');
        }
        if (staIp.isEmpty) {
          throw StateError('Wi-Fi STA IP unknown after join');
        }
        final grillIp = staIp;
        log('wifi_ok $tag ssid=$ssid ip=$grillIp');

        final radioDeviceId =
            radioDeviceIdFromAdvert(advert) ?? 'cst1pot-$mac5';
        await AppSetupStore.markSetupDone(
          host: displayHost,
          mqttId: radioDeviceId,
        );
        await AppSetupStore.saveLastWifiSsid(ssid);
        await AppSetupStore.saveLastWifiPass(wifiPass);
        await AppSetupStore.saveSmokerDisplayName(smokerName);
        await ControllerRegistry.instance.ensureLoaded();
        await ControllerRegistry.instance.confirmPhoneProvisioned(radioDeviceId);
        await link.applyActiveControllerFromPrefs();

        final splitHost = splitMdnsFromAdvert(advert);
        await ble.releaseFromSetup();
        // iOS Local Network: re-prime after long BLE; errno 65 without this.
        await TailscalePlatform.primeLocalNetwork();
        await Future<void>.delayed(const Duration(seconds: 2));
        link.applyTwoCpuDiscovery(splitMcu: true);
        await AppSetupStore.saveLastLanIp(grillIp);
        await ui('Cycle $n — LAN connect');
        var connected = false;
        final lanTargets = <String>[
          grillIp,
          if (splitHost != null && splitHost.isNotEmpty) splitHost,
          displayHost,
        ];
        for (final target in lanTargets) {
          if (target.isEmpty) continue;
          final ok = await link.connectWithRetry(
            host: target,
            maxAttempts: 12,
            delay: const Duration(seconds: 2),
            initialDelay: const Duration(seconds: 2),
          );
          if (ok && link.state.value.connected) {
            connected = true;
            log('lan_ok $tag via $target');
            break;
          }
          await link.disconnect(clearState: true);
        }
        if (!connected) {
          throw StateError(
            'LAN MQTT connect failed (tried ip=$grillIp mdns=$splitHost display=$displayHost)',
          );
        }
        for (var w = 0; w < 20; w++) {
          await tester.pump(const Duration(seconds: 1));
          if (link.state.value.chamberF != null &&
              link.state.value.chamberF! > 0) {
            break;
          }
        }

        await ui('Cycle $n — settle 60s');
        var samples = 0;
        for (var s = 0; s < 60; s++) {
          await tester.pump(const Duration(seconds: 1));
          final st = link.state.value;
          final ch = st.chamberF;
          if (ch != null && ch > 0) samples++;
        }
        log('settle $tag chamber_samples=$samples temp=${link.state.value.chamberF}');

        await ui('Cycle $n — Heat 10s');
        await link.setCookMode('Heat');
        await tester.pump(const Duration(seconds: 10));
        await ui('Cycle $n — Smoke 10s');
        await link.setCookMode('Smoke');
        await tester.pump(const Duration(seconds: 10));
        await ui('Cycle $n — Off 10s');
        await link.setCookMode('Off');
        await tester.pump(const Duration(seconds: 10));
        if (link.state.value.go) {
          throw StateError('Go still on after Off');
        }
        log('cook_ok $tag');

        await ui('Cycle $n — factory reset');
        if (n.isOdd) {
          await link.factoryReset();
          await link.clearPhoneSetupForReprovision();
          log('reset_phone $tag');
        } else {
          log('panel_factory_reset $tag');
          for (var w = 0; w < 25; w++) {
            await tester.pump(const Duration(seconds: 1));
          }
          await link.clearPhoneSetupForReprovision();
          log('reset_panel_wait_done $tag');
        }
        await link.disconnect(clearState: true);
        await tester.pump(const Duration(seconds: 5));
      } catch (e, st) {
        final msg = '$tag $e';
        failures.add(msg);
        log('FAIL $msg');
        // ignore: avoid_print
        print(st);
        await link.clearPhoneSetupForReprovision();
        await ble.releaseFromSetup();
        try {
          await link.factoryReset();
        } catch (_) {}
        await link.disconnect(clearState: true);
      }
    }

    for (var n = 1; n <= iterations; n++) {
      await runCycle(n);
    }

    await ble.releaseFromSetup();
    await link.dispose();

    log('summary ok=${iterations - failures.length} fail=${failures.length}');
    for (final f in failures) {
      log('summary_fail $f');
    }
    if (failures.isNotEmpty) {
      fail('${failures.length} cycle(s) failed — see SOAK: lines in log');
    }
  }, timeout: Timeout(Duration(minutes: iterations * 12)));
}
