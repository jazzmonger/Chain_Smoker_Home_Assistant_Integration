import 'dart:convert';

import 'package:cst_1pot/esphome_link.dart';
import 'package:cst_1pot/lan_host.dart';
import 'package:cst_1pot/models/esphome_entities.dart';
import 'package:cst_1pot/tailscale_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import 'integration_test_status.dart';

/// On-device: phone must write setpoint to grill `web_server` (not just read SSE).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const host = String.fromEnvironment(
    'CST_LAN_HOST',
    defaultValue: '192.168.1.157',
  );
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';
  final requireDevice =
      const String.fromEnvironment('CST_REQUIRE_DEVICE_TEST') == '1';

  Future<double?> grillSetpointF(String grillHost) async {
    final h = LanHost.httpHost(grillHost);
    final uri = Uri.parse(
      'http://$h/number/${Cs1PotEntities.slugSetpoint}',
    );
    final r = await http.get(uri).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) return null;
    final v = j['value'];
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim());
    return null;
  }

  testWidgets('EsphomeLink SET+ changes grill number entity', (tester) async {
    await pumpIntegrationStatus(tester, 'Reading grill setpoint…');
    await TailscalePlatform.primeLocalNetwork();

    final candidates = <String>[
      host,
      'chainsmoker1pot-3190.local',
      '192.168.1.157',
    ];
    String? grillHost;
    double? before;
    for (final h in candidates) {
      before = await grillSetpointF(h);
      if (before != null) {
        grillHost = h;
        break;
      }
    }

    if (before == null || grillHost == null) {
      await pumpIntegrationStatus(
        tester,
        'FAIL: cannot read grill setpoint on LAN',
      );
      expect(
        requireDevice,
        isFalse,
        reason: 'Phone not on controller Wi-Fi or grill offline',
      );
      return;
    }

    await pumpIntegrationStatus(
      tester,
      'Grill ${before!.round()} F — connecting link…',
    );

    final link = EsphomeLink();
    var connected = false;
    for (final h in candidates) {
      connected = await link.connectWithRetry(
        host: h,
        maxAttempts: 6,
        delay: const Duration(seconds: 2),
      );
      if (connected) break;
    }
    expect(connected, isTrue, reason: 'EsphomeLink to $grillHost');

    if (before! >= 445) {
      await link.setSetpoint(280);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      before = await grillSetpointF(grillHost);
    }
    await pumpIntegrationStatus(tester, 'Tapping SET+ via link.adjustSetpoint…');
    await link.adjustSetpoint(5);

    await Future<void>.delayed(const Duration(milliseconds: 800));
    final after = await grillSetpointF(grillHost);
    await link.dispose();

    final ok = after != null && after > before!;
    await pumpIntegrationStatus(
      tester,
      ok
          ? 'PASS: grill ${before!.round()} -> ${after!.round()} F'
          : 'FAIL: grill still ${after?.round() ?? before!.round()} F (wanted higher)',
    );

    expect(
      after,
      isNotNull,
      reason: 'Grill setpoint read after write',
    );
    expect(
      after!,
      greaterThan(before!),
      reason: 'Phone SET+ must raise smoker_set_temperature on grill',
    );
  }, skip: skip);
}
