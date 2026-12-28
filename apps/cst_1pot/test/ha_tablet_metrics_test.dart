import 'package:cst_1pot/ha_dashboard/ha_tablet_metrics.dart';
import 'package:cst_1pot/models/device_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tablet layout is used for iPad landscape and desktop widths', () {
    expect(HaTabletLayout.useTablet(const Size(1024, 768)), isTrue);
    expect(HaTabletLayout.useTablet(const Size(1280, 800)), isTrue);
    expect(HaTabletLayout.useTablet(const Size(390, 844)), isFalse);
    expect(HaTabletLayout.useTablet(const Size(820, 1180)), isFalse);
  });

  test('cook clock formats hours and minutes', () {
    expect(haTabletCookClock(15 * 3600 + 38 * 60), '15:38');
    expect(haTabletCookClock(0), '0:00');
  });

  test('auger percent uses live on/off seconds', () {
    expect(
      haTabletAugerPercent(
        {'auger_on_s': 2.4, 'auger_off_s': 2.7},
        augerOn: true,
      ),
      47,
    );
    expect(haTabletAugerPercent(null, augerOn: false), 0);
  });

  test('firepot status reports LIT while the pit is hot', () {
    expect(
      haTabletFirepotStatus(
        go: true,
        firepotF: 529,
        hotrodOn: false,
        firepotSensorError: false,
      ),
      'LIT',
    );
    expect(
      haTabletFirepotStatus(
        go: false,
        firepotF: 80,
        hotrodOn: false,
        firepotSensorError: false,
      ),
      'OFF',
    );
  });

  test('demo recipe line uses recipe mode', () {
    expect(
      haTabletRecipeModeLine(
        const DeviceState(setpointF: 275),
        demo: true,
      ),
      'Recipe Mode • FINISH 275°F',
    );
  });

  test('idle recipe view has no steps', () {
    final view = haTabletRecipeView(
      state: DeviceState.empty,
      demo: false,
    );
    expect(view.idle, isTrue);
    expect(view.steps, isEmpty);
  });

  test('running recipe marks earlier steps done and the current step active', () {
    final view = haTabletRecipeView(
      state: const DeviceState(
        recipeStatus: 'running',
        recipeStep: 1,
        recipeStepCount: 3,
        recipeWaitingName: 'Brisket',
      ),
      demo: false,
    );
    expect(view.idle, isFalse);
    expect(view.steps[0].status, 'done');
    expect(view.steps[1].status, 'active');
    expect(view.steps[2].status, 'pending');
  });
}
