import 'package:cst_1pot/ha_dashboard/ha_tablet_control.dart';
import 'package:cst_1pot/ha_dashboard/ha_tablet_graph.dart';
import 'package:cst_1pot/ha_dashboard/ha_tablet_left_panel.dart';
import 'package:cst_1pot/ha_dashboard/ha_tablet_metrics.dart';
import 'package:cst_1pot/temp_history.dart';
import 'package:cst_1pot/widgets/all_temps_series_chip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('left panel shows logo, mode pills, pellet level, and nav',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(292, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HaTabletLeftPanel(
            smokerName: 'BBQ Master deck #1',
            connected: true,
            offOn: false,
            heatOn: true,
            smokeOn: false,
            controlsEnabled: true,
            chamberF: 275,
            firepotF: 529,
            setpointF: 275,
            unitsFahrenheit: true,
            fanOn: true,
            augerOn: true,
            ignOn: true,
            cloudOn: true,
            bleOn: true,
            wifiOn: true,
            pelletPct: 78,
            recipeLine: 'Recipe Mode • FINISH 275°F',
            tabIndex: 0,
            showTuning: false,
            onOff: () {},
            onHeat: () {},
            onSmoke: () {},
            onMinus: () {},
            onPlus: () {},
            onSelectTab: (_) {},
          ),
        ),
      ),
    );
    expect(find.textContaining('BBQ Master deck #1'), findsOneWidget);
    expect(find.textContaining('CONNECTED'), findsOneWidget);
    expect(find.text('Heat'), findsOneWidget);
    expect(find.text('PELLET LEVEL'), findsOneWidget);
    expect(find.text('78%'), findsOneWidget);
    expect(find.text('Control'), findsOneWidget);
    expect(find.text('Temps'), findsOneWidget);
    expect(find.text('Recipes'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('control view shows probe pills, graph chips, and recipe steps',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final chamber = TempHistory()..push(225, force: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HaTabletControlView(
            cookSeconds: 15 * 3600 + 38 * 60,
            cookTarget: const Duration(hours: 18),
            igniterOn: false,
            augerLabel: '47%',
            fanOn: true,
            firepotStatus: 'LIT',
            probes: const [
              HaTabletProbePillData(
                key: 'cloud:rfx-flat',
                label: 'RFX Flat',
                tempF: 191,
                color: Color(0xFF22D3EE),
                enabled: true,
                alert: TempsPillAlert.armed,
              ),
              HaTabletProbePillData(
                key: 'cloud:rfx-point',
                label: 'RFX Point',
                tempF: 194,
                color: Color(0xFF60A5FA),
                enabled: true,
                alert: TempsPillAlert.none,
              ),
            ],
            chamberOn: true,
            setOn: true,
            fireOn: true,
            chamberAlert: TempsPillAlert.none,
            setAlert: TempsPillAlert.none,
            fireAlert: TempsPillAlert.none,
            series: [
              HaTabletGraphSeries(
                id: 'chamber',
                history: chamber,
                color: const Color(0xFFE8C547),
              ),
            ],
            window: const Duration(hours: 12),
            elapsedOrigin: null,
            recipe: const HaTabletRecipeView(
              title: 'RECIPE STEPS',
              subtitle: '18-hr Full Packer Brisket',
              idle: false,
              steps: [
                HaTabletRecipeStep(
                  index: 1,
                  title: 'Ignite & Smoke 2 hrs',
                  detail: 'Lvl 3 (170-190°F)',
                  status: 'done',
                ),
                HaTabletRecipeStep(
                  index: 4,
                  title: 'Wrap & Bump',
                  detail: '275°F',
                  status: 'active',
                ),
              ],
            ),
            pushAlertsOn: true,
            unitsFahrenheit: true,
            onAddProbe: () {},
            onMenu: () {},
            onToggleProbe: (_) {},
            onHoldProbe: (_) {},
            onToggleChamber: () {},
            onToggleSet: () {},
            onToggleFire: () {},
            onHoldChamber: () {},
            onHoldSet: () {},
            onHoldFire: () {},
            onWindow: (_) {},
            onOpenRecipes: () {},
            onOpenAlerts: () {},
          ),
        ),
      ),
    );
    expect(find.text('COOK CLOCK'), findsOneWidget);
    expect(find.textContaining('15:38'), findsOneWidget);
    expect(find.text('IGNITER'), findsOneWidget);
    expect(find.text('AUGER'), findsOneWidget);
    expect(find.text('47%'), findsOneWidget);
    expect(find.text('FAN'), findsOneWidget);
    expect(find.text('ON'), findsWidgets);
    expect(find.text('FIREPOT'), findsOneWidget);
    expect(find.text('LIT'), findsOneWidget);
    expect(find.text('RFX Flat'), findsOneWidget);
    expect(find.text('CHAMBER & PROBES'), findsOneWidget);
    expect(find.text('Chamber'), findsOneWidget);
    expect(find.text('Set'), findsOneWidget);
    expect(find.text('Fire'), findsOneWidget);
    expect(find.text('12h'), findsOneWidget);
    expect(find.text('RECIPE STEPS'), findsOneWidget);
    expect(find.text('PUSH ALERTS ON'), findsOneWidget);
    expect(find.textContaining('%'), findsWidgets);
    expect(find.text('FAN'), findsOneWidget);
  });
}
