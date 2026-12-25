import 'package:cst_1pot/app_setup_store.dart';
import 'package:cst_1pot/automation_semantics.dart';
import 'package:cst_1pot/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'integration_test_status.dart';

/// UI-driven first-run onboarding: BLE discover/pair, name, portal, Wi-Fi, home connect.
///
/// Mac: `./scripts/cst-onboarding-e2e.sh` (Allow tapper + env files).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final cycles = int.tryParse(
        const String.fromEnvironment('CST_ONBOARDING_CYCLES', defaultValue: '1'),
      ) ??
      1;
  final email = const String.fromEnvironment('CST_PORTAL_EMAIL');
  final portalPass = const String.fromEnvironment('CST_PORTAL_PASSWORD');
  final signIn = const String.fromEnvironment('CST_PORTAL_SIGN_IN') == '1';
  final wifiSsid = const String.fromEnvironment('CST_WIFI_SSID');
  final wifiPass = const String.fromEnvironment('CST_WIFI_PASS');
  final smokerName =
      const String.fromEnvironment('CST_SMOKER_NAME', defaultValue: 'Back Yard');
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';

  void log(String line) {
    // ignore: avoid_print
    print('ONBOARD:$line');
  }

  Future<void> pumpFor(WidgetTester tester, Duration d) async {
    final end = DateTime.now().add(d);
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<bool> waitForSemantics(
    WidgetTester tester,
    String label, {
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.bySemanticsLabel(label).evaluate().isNotEmpty) return true;
    }
    return false;
  }

  Future<void> tapSemantics(WidgetTester tester, String label) async {
    final f = find.bySemanticsLabel(label);
    expect(f, findsWidgets);
    await tester.tap(f.first);
    await tester.pump();
  }

  Future<void> maybeTapPermissions(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
      if (find.text('Allow Required Permissions').evaluate().isEmpty) return;
    }
  }

  Future<void> tapPortalLinkAnyway(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 1));
      final link = find.text('Link anyway');
      if (link.evaluate().isNotEmpty) {
        await tester.tap(link.first);
        await tester.pump();
        return;
      }
    }
  }

  String? pickSsidFromList(List<String> labels, String want) {
    if (want.trim().isEmpty) return labels.isNotEmpty ? labels.first : null;
    final norm = want.replaceAll(' ', '').toLowerCase();
    for (final n in labels) {
      if (n.replaceAll(' ', '').toLowerCase() == norm) return n;
    }
    for (final n in labels) {
      final l = n.toLowerCase();
      if (l.contains('vs') && l.contains('2.4')) return n;
    }
    return labels.isNotEmpty ? labels.first : null;
  }

  Future<void> runCycle(WidgetTester tester, int cycle) async {
    log('cycle=$cycle start');
    await pumpIntegrationStatus(tester, 'Cycle $cycle — clear app reprovision');
    await AppSetupStore.clearForReprovision();

    app.main();
    await tester.pump();
    await maybeTapPermissions(tester);

    await pumpIntegrationStatus(tester, 'Cycle $cycle — BLE scan');
    final scanReady = await waitForSemantics(
      tester,
      AutomationSemantics.onboardingBlePick,
      timeout: const Duration(minutes: 2),
    );
    if (!scanReady) {
      final alt = find.textContaining('CST1Pot');
      if (alt.evaluate().isEmpty) {
        final scanning = find.textContaining('Scanning');
        if (scanning.evaluate().isEmpty) {
          fail('BLE setup did not appear (no controller row / not scanning)');
        }
        await pumpFor(tester, const Duration(seconds: 10));
      }
    } else {
      await pumpFor(tester, const Duration(seconds: 2));
    }

    await pumpIntegrationStatus(tester, 'Cycle $cycle — pick controller');
    final pick = find.bySemanticsLabel(AutomationSemantics.onboardingBlePick);
    if (pick.evaluate().isEmpty) {
      final byName = find.textContaining('CST1Pot');
      expect(byName, findsWidgets, reason: 'No BLE controller in scan list');
      await tester.tap(byName.first);
    } else {
      await tester.tap(pick.first);
    }
    await tester.pump();

    await pumpIntegrationStatus(tester, 'Cycle $cycle — panel Allow (Appium)');
    var paired = false;
    for (var w = 0; w < 240; w++) {
      await tester.pump(const Duration(seconds: 1));
      if (find.text('Name your device').evaluate().isNotEmpty) {
        paired = true;
        break;
      }
    }
    expect(paired, isTrue, reason: 'Timed out waiting for BLE pair (panel Allow)');

    await pumpIntegrationStatus(tester, 'Cycle $cycle — name controller');
    expect(find.text('Name your device'), findsOneWidget);
    final suggestion = find.text(smokerName);
    if (suggestion.evaluate().isNotEmpty) {
      await tester.tap(suggestion.first);
      await tester.pump();
    } else {
      final custom = find.text('Custom');
      if (custom.evaluate().isNotEmpty) {
        await tester.tap(custom.first);
        await tester.pump();
        final fields = find.byType(TextField);
        if (fields.evaluate().isNotEmpty) {
          await tester.enterText(fields.first, smokerName);
          await tester.pump();
        }
      }
    }
    await tapSemantics(tester, AutomationSemantics.onboardingNameContinue);
    for (var w = 0; w < 30; w++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (find.text('Cell phone number').evaluate().isNotEmpty) break;
      if (find.text('Online portal').evaluate().isNotEmpty) break;
      if (find.text('Choose your Wi-Fi network').evaluate().isNotEmpty) break;
    }

    if (find.text('Cell phone number').evaluate().isNotEmpty) {
      final phoneFields = find.byType(TextField);
      expect(phoneFields, findsWidgets);
      await tester.enterText(phoneFields.first, '3035550100');
      await tester.pump();
      await tapSemantics(tester, AutomationSemantics.onboardingCellPhoneContinue);
      for (var w = 0; w < 30; w++) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.text('Online portal').evaluate().isNotEmpty) break;
      }
    }

    await pumpIntegrationStatus(tester, 'Cycle $cycle — portal');
    expect(find.text('Online portal'), findsOneWidget);
    if (signIn) {
      await tapSemantics(tester, AutomationSemantics.onboardingPortalSignIn);
      await tester.pump();
    }
    final emailFields = find.byType(TextField);
    expect(emailFields, findsWidgets);
    await tester.enterText(emailFields.at(0), email);
    await tester.enterText(emailFields.at(1), portalPass);
    if (!signIn && emailFields.evaluate().length >= 3) {
      await tester.enterText(emailFields.at(2), portalPass);
    }
    await tester.pump();
    await tapSemantics(tester, AutomationSemantics.onboardingPortalSubmit);
    await tapPortalLinkAnyway(tester);

    await pumpIntegrationStatus(tester, 'Cycle $cycle — portal success → Wi-Fi');
    for (var w = 0; w < 120; w++) {
      await tester.pump(const Duration(seconds: 1));
      if (find.text('Choose your Wi-Fi network').evaluate().isNotEmpty) break;
    }
    expect(find.text('Choose your Wi-Fi network'), findsOneWidget);

    await pumpIntegrationStatus(tester, 'Cycle $cycle — Wi-Fi credentials');
    final netTiles = find.byType(ListTile);
    final labels = <String>[];
    for (final e in netTiles.evaluate()) {
      final w = e.widget;
      if (w is ListTile && w.title is Text) {
        labels.add((w.title! as Text).data ?? '');
      }
    }
    final chosen = pickSsidFromList(labels, wifiSsid);
    if (chosen == null || chosen.isEmpty) {
      fail('No Wi-Fi networks listed near controller (check 2.4 GHz scan)');
    }
    await tester.tap(find.text(chosen).first);
    await tester.pump();
    await pumpFor(tester, const Duration(seconds: 1));
    final passField = find.byType(TextField);
    expect(passField, findsWidgets);
    await tester.enterText(passField.first, wifiPass);
    await pumpFor(tester, const Duration(seconds: 2));

    await pumpIntegrationStatus(tester, 'Cycle $cycle — wait for home connect');
    final connected = await waitForSemantics(
      tester,
      AutomationSemantics.smokerConnected,
      timeout: const Duration(minutes: 8),
    );
    expect(
      connected,
      isTrue,
      reason: 'Expected ${AutomationSemantics.smokerConnected} after Wi-Fi provision',
    );
    log('cycle=$cycle pass');
  }

  testWidgets('onboarding full UI x$cycles', (tester) async {
    if (skip) return;
    if (email.isEmpty || portalPass.isEmpty || wifiPass.isEmpty) {
      fail(
        'Set CST_PORTAL_EMAIL, CST_PORTAL_PASSWORD, CST_WIFI_PASS '
        '(scripts/cst-test-portal.env + cst-test-wifi.env or dart-define)',
      );
    }

    for (var c = 1; c <= cycles; c++) {
      await runCycle(tester, c);
      if (c < cycles) {
        await pumpIntegrationStatus(tester, 'Between cycles — factory reset not automated; re-run from cleared state');
        await AppSetupStore.clearForReprovision();
        await pumpFor(tester, const Duration(seconds: 5));
      }
    }
  }, timeout: Timeout(Duration(minutes: cycles * 35 + 10)));
}
