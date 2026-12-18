import 'temp_units.dart';

/// Chamber RTD trim stored on the controller (added to raw MAX31865 F).
/// UI shows trim relative to [factoryZeroF] (0 = no offset).
abstract final class ChamberRtdCal {
  static const factoryZeroF = 0.0;

  static double userDelta(double absoluteOffsetF) =>
      absoluteOffsetF - factoryZeroF;

  static String formatUserDelta(
    double absoluteOffsetF, {
    bool unitsFahrenheit = true,
  }) {
    return TempUnits.formatDelta(
      userDelta(absoluteOffsetF),
      unitsFahrenheit,
    );
  }
}
