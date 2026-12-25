import 'package:cst_1pot/esphome_link.dart';
import 'package:cst_1pot/tailscale_platform.dart' show TailnetDirectProbe, TailscalePlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'integration_test_status.dart';

/// On-device: proves HTTP reachability from the phone to the bench controller.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const host = String.fromEnvironment(
    'CST_LAN_HOST',
    defaultValue: 'chainsmoker1pot-3190.local',
  );
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';
  final requireDevice =
      const String.fromEnvironment('CST_REQUIRE_DEVICE_TEST') == '1';
  final quick = const String.fromEnvironment('CST_QUICK_INTEGRATION') == '1';
  final probeAttempts = quick ? 3 : 6;
  final probeDelaySec = quick ? 2 : 4;

  testWidgets('phone reaches controller (probe + EsphomeLink)', (tester) async {
    await pumpIntegrationStatus(tester, 'Probing controller on Wi-Fi…');

    const fallbacks = <String>[
      host,
      '192.168.1.157',
      'chainsmoker1pot-3190.local',
    ];
    final hosts = <String>[];
    for (final h in fallbacks) {
      final t = h.trim();
      if (t.isNotEmpty && !hosts.contains(t)) hosts.add(t);
    }

    TailnetDirectProbe probe = const TailnetDirectProbe(reachable: false);
    String? reachedHost;
    for (var attempt = 0; attempt < probeAttempts; attempt++) {
      await pumpIntegrationStatus(
        tester,
        'LAN probe ${attempt + 1}/$probeAttempts\n${hosts.join(', ')}',
      );
      await TailscalePlatform.primeLocalNetwork();
      await Future<void>.delayed(Duration(seconds: probeDelaySec));
      for (final h in hosts) {
        probe = await TailscalePlatform.probeDirectHttp(
          host: h,
          timeout: Duration(seconds: quick ? 5 : 8),
        );
        if (probe.reachable) {
          reachedHost = h;
          break;
        }
      }
      if (probe.reachable) break;
    }

    await pumpIntegrationStatus(
      tester,
      probe.reachable
          ? 'HTTP OK on $reachedHost — connecting…'
          : 'No HTTP yet — trying EsphomeLink anyway…',
    );

    final link = EsphomeLink();
    var connected = false;
    for (final h in hosts) {
      if (!probe.reachable && h != hosts.first) continue;
      connected = await link.connectWithRetry(
        host: h,
        maxAttempts: quick ? 4 : 8,
        delay: const Duration(seconds: 2),
      );
      if (connected) break;
    }
    await link.dispose();

    await pumpIntegrationStatus(
      tester,
      connected
          ? 'PASS: connected to controller'
          : 'FAIL: controller not reachable on LAN',
    );

    if (!probe.reachable && !connected) {
      expect(
        requireDevice,
        isFalse,
        reason:
            'Phone cannot reach controller — join same Wi-Fi, provision grill after erase-flash, allow Local Network for Chain Smoker.',
      );
      return;
    }
    expect(connected, isTrue, reason: 'EsphomeLink session to bench controller');
  }, skip: skip);
}
