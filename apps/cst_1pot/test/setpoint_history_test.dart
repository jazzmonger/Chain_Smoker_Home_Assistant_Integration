import 'package:cst_1pot/ha/ha_temp_history.dart';
import 'package:cst_1pot/ha_dashboard/ha_tablet_graph.dart';
import 'package:cst_1pot/setpoint_history.dart';
import 'package:cst_1pot/temp_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rejects placeholder-range and missing setpoints', () {
    expect(isValidCookSetpointF(null), isFalse);
    expect(isValidCookSetpointF(0), isFalse);
    expect(isValidCookSetpointF(-5), isFalse);
    expect(isValidCookSetpointF(double.nan), isFalse);
    expect(isValidCookSetpointF(265), isTrue);
  });

  test('does not record the 225 default before live data arrives', () {
    expect(
      liveSetpointSampleF(
        grillDataLive: false,
        live: null,
        fallbackF: 225,
      ),
      isNull,
    );
    expect(
      liveSetpointSampleF(
        grillDataLive: true,
        live: {'setpoint_f': 265},
        fallbackF: 225,
      ),
      265,
    );
  });

  test('drops an isolated 225 spike between 265 samples', () {
    final t0 = DateTime.utc(2026, 12, 29, 17, 0);
    final cleaned = sanitizeSetpointSamples([
      (at: t0, f: 265),
      (at: t0.add(const Duration(seconds: 5)), f: 265),
      (at: t0.add(const Duration(seconds: 10)), f: 225),
      (at: t0.add(const Duration(seconds: 15)), f: 265),
    ]);
    expect(cleaned.map((s) => s.f), [265, 265, 265]);
  });

  test('keeps a real setpoint step', () {
    final t0 = DateTime.utc(2026, 12, 29, 17, 0);
    final cleaned = sanitizeSetpointSamples([
      (at: t0, f: 225),
      (at: t0.add(const Duration(seconds: 5)), f: 225),
      (at: t0.add(const Duration(seconds: 10)), f: 265),
      (at: t0.add(const Duration(seconds: 15)), f: 265),
    ]);
    expect(cleaned.map((s) => s.f), [225, 225, 265, 265]);
  });

  test('step vertices hold the previous setpoint until the change', () {
    final t0 = DateTime.utc(2026, 12, 29, 17, 0);
    final t1 = t0.add(const Duration(minutes: 2));
    final vertices = setpointStepVertices([
      (at: t0, f: 265),
      (at: t1, f: 245),
    ]);
    expect(vertices, [
      (at: t0, f: 265),
      (at: t1, f: 265),
      (at: t1, f: 245),
    ]);
  });

  test('merge prefers the portal setpoint and drops a coordinator 225 clash', () {
    final merged = mergeHaTempHistory(
      portal: {
        'device_id': 'grill-1',
        'setpoint_points': [
          [1000, 265],
          [2000, 265],
        ],
      },
      history: {
        'device_id': 'grill-1',
        'setpoint_points': [
          [1000, 225],
          [2000, 0],
          [3000, 265],
        ],
      },
    );
    expect(merged, isNotNull);
    expect(merged!['setpoint_points'], [
      [1000, 265],
      [2000, 265],
      [3000, 265],
    ]);
  });

  test('Control scrub reads the held setpoint, not a ramp', () {
    final hist = TempHistory();
    final t0 = DateTime.now().subtract(const Duration(minutes: 4));
    hist.push(265, at: t0, force: true);
    hist.push(245, at: t0.add(const Duration(minutes: 2)), force: true);
    final series = HaTabletGraphSeries(
      id: 'set',
      history: hist,
      color: const Color(0xFFD4D4D8),
      dashed: true,
      step: true,
    );
    expect(
      haTabletSeriesValueAt(series, t0.add(const Duration(minutes: 1))),
      265,
    );
  });
}
