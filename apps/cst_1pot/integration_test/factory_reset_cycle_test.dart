import 'dart:convert';

import 'package:cst_1pot/app_setup_store.dart';
import 'package:cst_1pot/automation_semantics.dart';
import 'package:cst_1pot/ble/ble_provision_client.dart';
import 'package:cst_1pot/ble/cs1pot_ble_constants.dart';
import 'package:cst_1pot/esphome_link.dart';
import 'package:cst_1pot/lan_host.dart';
import 'package:cst_1pot/main.dart' as app;
import 'package:cst_1pot/tailscale_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

/// Full factory-reset cycles: controller NVS wipe + BLE Wi-Fi reprovision + LAN connect.
///
/// Requires --dart-define=CST_WIFI_SSID / CST_WIFI_PASS (see scripts/cst-test-wifi.env).
/// Tap **Allow** on the panel when the pair code appears (each cycle after reset).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final cycles = int.tryParse(
        const String.fromEnvironment('CST_FACTORY_CYCLES', defaultValue: '10'),
      ) ??
      10;
  final envSsid = const String.fromEnvironment('CST_WIFI_SSID');
  final envPass = const String.fromEnvironment('CST_WIFI_PASS');
  final host = const String.fromEnvironment(
    'CST_LAN_HOST',
    defaultValue: Cs1PotBle.skipConnectHost,
  );
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';

  testWidgets('factory reset x$cycles (controller + app reprovision)', (tester) async {
    if (skip) return;
    var ssid = envSsid;
    var pass = envPass;
    if (ssid.isEmpty) {
      ssid = (await AppSetupStore.loadLastWifiSsid()) ?? '';
    }
    if (pass.isEmpty) {
      pass = (await AppSetupStore.loadLastWifiPass()) ?? '';
    }
    final displayHost = LanHost.normalizeDisplay(host) ?? host;
    if (ssid.isEmpty) {
      for (final h in <String>[displayHost, '192.168.1.157']) {
        try {
          final uri = Uri.parse('http://$h/text_sensor/WiFi%20SSID');
          final r = await http.get(uri).timeout(const Duration(seconds: 5));
          if (r.statusCode == 200) {
            final j = jsonDecode(r.body) as Map<String, dynamic>;
            final v = j['value']?.toString() ?? '';
            if (v.isNotEmpty) {
              ssid = v;
              break;
            }
          }
        } catch (_) {}
      }
    }
    if (ssid.isEmpty || pass.isEmpty) {
      fail(
        'Need Wi-Fi password: scripts/cst-test-wifi.env (CST_WIFI_PASS) or saved in app from BLE setup.',
      );
    }

    // Bluetooth has one owner. Each provision pass claims it for setup and
    // releases it before the cook link takes over on Wi-Fi.
    var ble = BleProvisionClient.claimForSetup();
    final link = EsphomeLink();

    Future<void> bleProvisionAndConnect(int cycleLabel) async {
      await AppSetupStore.clearForReprovision();
      await AppSetupStore.clearTailnetHost();

      await TailscalePlatform.primeLocalNetwork();
      await ble.releaseFromSetup();
      ble = BleProvisionClient.claimForSetup();
      await ble.scanAndConnect(timeout: const Duration(seconds: 25));
      await ble.requestPairing();
      await ble.readPairCode(timeout: const Duration(seconds: 30));
      await ble.waitUntilPaired(timeout: const Duration(seconds: 180));

      await ble.sendCfg('WIFI_SSID', ssid);
      await ble.sendCfg('WIFI_PASS', pass);
      await ble.syncLanHostnameToSmoker(displayHost);
      await ble.applyWifi();
      await Future<void>.delayed(const Duration(seconds: 12));
      await ble.releaseFromSetup();

      await AppSetupStore.markSetupDone(host: displayHost);
      await AppSetupStore.saveLastWifiSsid(ssid);
      await AppSetupStore.saveLastWifiPass(pass);

      final ok = await link.connectWithRetry(
        host: displayHost,
        maxAttempts: 20,
        delay: const Duration(seconds: 3),
        initialDelay: const Duration(seconds: 5),
      );
      expect(ok, isTrue, reason: 'cycle $cycleLabel: LAN connect after BLE provision');
      expect(link.state.value.connected, isTrue);
      expect(link.baseUrl, isNotEmpty);
    }

    for (var n = 1; n <= cycles; n++) {
      await bleProvisionAndConnect(n);
      await link.factoryReset();
      await link.disconnect(clearState: true);
      await AppSetupStore.clearForReprovision();
      await Future<void>.delayed(const Duration(seconds: 75));
    }

    await bleProvisionAndConnect(cycles + 1);

    await ble.releaseFromSetup();
    await link.dispose();
  }, timeout: Timeout(Duration(minutes: cycles * 8)));

  testWidgets('app launch after factory cycles', (tester) async {
    if (skip) return;
    app.main();
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 2));
      if (find
          .bySemanticsLabel(AutomationSemantics.smokerConnected)
          .evaluate()
          .isNotEmpty) {
        return;
      }
      if (find
          .bySemanticsLabel(AutomationSemantics.smokerDisconnected)
          .evaluate()
          .isNotEmpty) {
        return;
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
