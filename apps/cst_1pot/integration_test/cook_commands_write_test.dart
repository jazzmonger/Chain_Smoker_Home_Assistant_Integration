import 'dart:convert';

import 'package:cst_1pot/esphome_link.dart';
import 'package:cst_1pot/lan_host.dart';
import 'package:cst_1pot/models/esphome_entities.dart';
import 'package:cst_1pot/tailscale_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import 'integration_test_status.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const mdnsHost = String.fromEnvironment(
    'CST_LAN_HOST',
    defaultValue: 'chainsmoker1pot-3190.local',
  );
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';

  Future<String?> grillSelect(String grillHost, String entitySlug) async {
    final h = LanHost.httpHost(grillHost);
    final uri = Uri.parse('http://$h/select/$entitySlug');
    final r = await http.get(uri).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) return null;
    final s = (j['state'] as String?)?.trim();
    return s == null || s.isEmpty ? null : s;
  }

  testWidgets('phone writes setpoint and P level over mDNS host', (tester) async {
    await pumpIntegrationStatus(tester, 'Connecting via $mdnsHost…');
    await TailscalePlatform.primeLocalNetwork();

    final link = EsphomeLink();
    final connected = await link.connectWithRetry(
      host: mdnsHost,
      maxAttempts: 8,
      delay: const Duration(seconds: 2),
    );
    expect(connected, isTrue, reason: 'LAN session via mDNS name');

    final beforeP = await grillSelect(mdnsHost, 'p_select');
    await pumpIntegrationStatus(tester, 'SET+ then smoke pill…');
    await link.adjustSetpoint(5);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final pTarget = Cs1PotEntities.pLevels[
        (Cs1PotEntities.pLevels.indexOf(link.state.value.pLevel) + 1) %
            Cs1PotEntities.pLevels.length];
    await link.setPLevel(pTarget);
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final afterP = await grillSelect(mdnsHost, 'p_select');
    await link.dispose();

    expect(
      afterP,
      pTarget,
      reason: 'P Select on grill should match phone setPLevel ($pTarget, was $beforeP)',
    );
  }, skip: skip);
}
