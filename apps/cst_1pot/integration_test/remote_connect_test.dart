import 'package:cst_1pot/app_setup_store.dart';
import 'package:cst_1pot/esphome_link.dart';
import 'package:cst_1pot/tailscale_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'integration_test_status.dart';

/// On-device: turn **Wi-Fi off** (cellular only) before running for a true remote test.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const benchIp = '192.168.1.157';
  const benchHost = 'chainsmoker1pot-3190.local';
  final requireRemote =
      const String.fromEnvironment('CST_REQUIRE_REMOTE_TEST') == '1';

  testWidgets('probe bench LAN from phone', (tester) async {
    await pumpIntegrationStatus(tester, 'Checking if phone is on controller LAN…');
    await TailscalePlatform.primeLocalNetwork();
    await Future<void>.delayed(const Duration(seconds: 2));
    final ipProbe = await TailscalePlatform.probeDirectHttp(
      host: benchIp,
      timeout: const Duration(seconds: 6),
    );
    final mdnsProbe = await TailscalePlatform.probeDirectHttp(
      host: benchHost,
      timeout: const Duration(seconds: 6),
    );
    final onSmokerLan = ipProbe.reachable || mdnsProbe.reachable;
    await pumpIntegrationStatus(
      tester,
      onSmokerLan
          ? 'On controller LAN (ip=${ipProbe.reachable} mdns=${mdnsProbe.reachable})'
          : 'Off controller LAN — good for VPN test',
    );
    // ignore: avoid_print
    print('REMOTE_TEST on_smoker_lan=$onSmokerLan ip=${ipProbe.reachable} mdns=${mdnsProbe.reachable}');
    if (requireRemote) {
      expect(onSmokerLan, isFalse, reason: 'Turn off Wi-Fi; use cellular only.');
    }
  });

  testWidgets('EsphomeLink away-from-home behavior', (tester) async {
    final savedHost = await AppSetupStore.loadHost() ?? benchHost;
    final tailIp = await AppSetupStore.loadTailnetHost();
    await pumpIntegrationStatus(
      tester,
      'Host: $savedHost\nTailnet IP: ${tailIp ?? "(none)"}',
    );

    await TailscalePlatform.primeLocalNetwork();
    final lanProbe = await TailscalePlatform.probeDirectHttp(host: benchIp);
    final onLan = lanProbe.reachable;

    if (!onLan && (tailIp == null || tailIp.isEmpty)) {
      await pumpIntegrationStatus(
        tester,
        'Need saved 100.x tailnet IP.\n'
        'At home: Online portal + Tailscale on grill, open app on Wi-Fi once.\n'
        'Phase 1: Tailscale app on iPhone, same tailnet.',
      );
    }

    final link = EsphomeLink();
    await pumpIntegrationStatus(tester, 'Connecting (LAN then tailnet)…');
    final ok = await link.connectWithRetry(
      host: savedHost,
      maxAttempts: onLan ? 6 : 4,
      delay: const Duration(seconds: 2),
    );
    final label = link.state.value.linkLabel;
    final connected = link.state.value.connected;
    final tailnet = link.state.value.tailnetLinked;
    await link.dispose();

    await pumpIntegrationStatus(
      tester,
      'ok=$ok connected=$connected tailnet=$tailnet\n$label',
    );

    // ignore: avoid_print
    print(
      'REMOTE_TEST connect_ok=$ok connected=$connected tailnet=$tailnet link_label=$label',
    );

    if (!onLan) {
      if (tailIp != null && tailIp.isNotEmpty) {
        expect(
          ok || label.contains('Tailnet'),
          isTrue,
          reason: 'Expected direct tailnet or explicit failure label',
        );
      } else {
        expect(ok, isFalse);
        expect(
          label,
          EsphomeLink.remoteUnavailableLabel,
          reason: 'No LAN and no tailnet — Remote unavailable',
        );
      }
    } else if (requireRemote) {
      fail('Still on controller LAN; disable Wi-Fi on the phone and re-run.');
    }
  });
}
