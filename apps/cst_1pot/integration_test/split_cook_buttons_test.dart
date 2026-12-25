import 'package:cst_1pot/automation_semantics.dart';
import 'package:cst_1pot/grill_mqtt.dart';
import 'package:cst_1pot/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Presses OFF / Heat / Smoke / setpoint on the real cook screen and checks
/// LAN MQTT cst/live. Runs [CST_BATTERY_CYCLES] times.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const host = String.fromEnvironment(
    'CST_LAN_HOST',
    defaultValue: '192.168.1.156',
  );
  const cycles = int.fromEnvironment('CST_BATTERY_CYCLES', defaultValue: 10);
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';

  Future<bool> waitSemantics(
    WidgetTester tester,
    String label, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final finder = find.bySemanticsLabel(label);
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 400));
      if (finder.evaluate().isNotEmpty) return true;
    }
    return false;
  }

  testWidgets('$cycles cook cycles (Heat/Smoke/setpoint/Off)', (tester) async {
    app.main();
    await tester.pump();

    if (find.text('Continue').evaluate().isNotEmpty) {
      fail(
        'App is on onboarding (Continue). Open CST 1-Pot normally, finish pairing, '
        'stay on Control, then run Appium: ./scripts/cst-appium-cook-battery.sh',
      );
    }

    final connected = await waitSemantics(
      tester,
      AutomationSemantics.smokerConnected,
    );
    expect(
      connected,
      isTrue,
      reason:
          'App never reached ${AutomationSemantics.smokerConnected} (check home Wi-Fi and controller MQTT).',
    );

    final heat = find.bySemanticsLabel(AutomationSemantics.modeHeat);
    var onCook = false;
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(seconds: 1));
      if (heat.evaluate().isNotEmpty) {
        onCook = true;
        break;
      }
    }
    expect(
      onCook,
      isTrue,
      reason: 'Heat button never appeared. The app is not on the cook screen.',
    );

    final frames = <Map<String, dynamic>>[];
    final watch = GrillMqtt(onLive: (j) {
      if (j['kind']?.toString() == 'cmd') return;
      frames.add(j);
    });
    watch.applyDefaultLanLogin();
    watch.bindClientId('cst-cook-battery');
    await watch.connect(host).timeout(const Duration(seconds: 12));

    Future<bool> heatEnabled() async {
      final nodes = heat.evaluate();
      if (nodes.isEmpty) return false;
      final node = tester.getSemantics(heat);
      return node.hasFlag(SemanticsFlag.isEnabled);
    }

    var enabled = false;
    for (var i = 0; i < 20 && !enabled; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      enabled = await heatEnabled();
    }
    expect(enabled, isTrue, reason: 'Heat is on screen but not tappable.');

    final notes = <String>[];
    Future<void> collectUiErrors() async {
      for (final el in find.byType(Text).evaluate()) {
        final w = el.widget;
        if (w is Text) {
          final t = w.data ?? '';
          if ((t.contains("didn't confirm") || t.contains('rejected')) &&
              !notes.contains(t)) {
            notes.add(t);
          }
        }
      }
    }

    Future<Map<String, dynamic>?> waitMode(String mode) async {
      final start = frames.length;
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(deadline)) {
        for (var i = start; i < frames.length; i++) {
          if (frames[i]['cook_mode']?.toString() == mode) return frames[i];
        }
        await collectUiErrors();
        await tester.pump(const Duration(milliseconds: 200));
      }
      await collectUiErrors();
      return null;
    }

    String detail() {
      final last = frames.isEmpty ? 'no status' : frames.last['cook_mode'];
      return 'frames=${frames.length} last=$last ${notes.join(" | ")}';
    }

    Future<void> forceOff() async {
      try {
        await watch.publishCmd({'go': false, 'cmd_id': 9001});
        await Future<void>.delayed(const Duration(milliseconds: 400));
      } catch (_) {}
    }

    try {
      for (var c = 1; c <= cycles; c++) {
        await tester.tap(heat);
        await tester.pump();
        final heated = await waitMode('Heat');
        expect(
          heated,
          isNotNull,
          reason: 'cycle $c: Heat tap failed. ${detail()}',
        );
        expect(notes, isEmpty, reason: 'cycle $c after Heat: ${detail()}');

        await tester.tap(find.bySemanticsLabel(AutomationSemantics.modeSmoke));
        await tester.pump();
        final smoked = await waitMode('Smoke');
        expect(
          smoked,
          isNotNull,
          reason: 'cycle $c: Smoke tap failed. ${detail()}',
        );
        expect(notes, isEmpty, reason: 'cycle $c after Smoke: ${detail()}');

        await tester.tap(find.bySemanticsLabel(AutomationSemantics.setpointPlus));
        await tester.pump(const Duration(milliseconds: 400));
        await collectUiErrors();
        expect(notes, isEmpty, reason: 'cycle $c after setpoint+: ${detail()}');

        await tester.tap(find.bySemanticsLabel(AutomationSemantics.setpointMinus));
        await tester.pump(const Duration(milliseconds: 400));
        await collectUiErrors();
        expect(notes, isEmpty, reason: 'cycle $c after setpoint-: ${detail()}');

        await tester.tap(find.bySemanticsLabel(AutomationSemantics.modeOff));
        await tester.pump();
        final off = await waitMode('Off');
        expect(
          off,
          isNotNull,
          reason: 'cycle $c: Off tap failed. ${detail()}',
        );
        expect(notes, isEmpty, reason: 'cycle $c after Off: ${detail()}');
        if (off!['go'] == true) {
          fail('cycle $c: Off left go true. ${detail()}');
        }
      }
    } finally {
      await forceOff();
      try {
        await watch.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }, skip: skip);
}
