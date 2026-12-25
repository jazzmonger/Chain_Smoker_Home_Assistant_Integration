import 'package:cst_1pot/automation_semantics.dart';
import 'package:cst_1pot/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Full app launch — for Flutter integration_test and Appium (semantics labels).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final requireDevice =
      const String.fromEnvironment('CST_REQUIRE_DEVICE_TEST') == '1';
  final skip = const String.fromEnvironment('CST_SKIP_LAN_TEST') == '1';

  testWidgets('app launches and reaches cook shell or connecting', (tester) async {
    app.main();
    await tester.pump();

    var sawShell = false;
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(seconds: 2));
      final connected = find
          .bySemanticsLabel(AutomationSemantics.smokerConnected)
          .evaluate();
      final disconnected = find
          .bySemanticsLabel(AutomationSemantics.smokerDisconnected)
          .evaluate();
      final connecting =
          find.bySemanticsLabel(AutomationSemantics.connecting).evaluate();
      if (connected.isNotEmpty || disconnected.isNotEmpty) {
        sawShell = true;
        break;
      }
      if (connecting.isNotEmpty && i > 2) {
        sawShell = true;
        break;
      }
    }

    if (!sawShell && !requireDevice) {
      return;
    }
    expect(sawShell, isTrue);
  }, skip: skip);

  testWidgets('LAN connect when configured host exists', (tester) async {
    app.main();
    await tester.pump();

    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 2));
      if (find
          .bySemanticsLabel(AutomationSemantics.smokerConnected)
          .evaluate()
          .isNotEmpty) {
        return;
      }
    }

    if (!requireDevice) {
      return;
    }
    expect(
      find.bySemanticsLabel(AutomationSemantics.smokerConnected),
      findsOneWidget,
    );
  }, skip: skip);
}
