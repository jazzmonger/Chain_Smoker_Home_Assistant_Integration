import 'package:cst_1pot/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Grill off Wi-Fi (e.g. after erase-flash): app should land on BLE setup, not hang on LAN connect.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('boot shows Bluetooth setup when controller is not on LAN', (tester) async {
    app.main();
    await tester.pump();

    var sawBle = false;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 1));
      if (find.text('Bluetooth setup').evaluate().isNotEmpty) {
        sawBle = true;
        break;
      }
      if (find.textContaining('CST1Pot').evaluate().isNotEmpty) {
        sawBle = true;
        break;
      }
    }

    // ignore: avoid_print
    print('BLE_FIRST_BOOT saw_ble_setup=$sawBle');
    expect(sawBle, isTrue, reason: 'Expected Bluetooth setup when controller HTTP is unreachable');
  });
}
