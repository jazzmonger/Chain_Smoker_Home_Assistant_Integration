/// Controller stores temperatures in Fahrenheit. Display per [unitsFahrenheit].
abstract final class TempUnits {
  /// Phone UI: F unless the user explicitly chose Celsius in Settings.
  /// When still on F, ignore stale grill telemetry that says Celsius.
  static bool phoneDisplayUnitsF({
    required bool? grillUnitsFahrenheit,
    required bool userChoseCelsius,
  }) {
    if (userChoseCelsius) {
      return grillUnitsFahrenheit ?? false;
    }
    return true;
  }

  @Deprecated('Use phoneDisplayUnitsF')
  static bool fromGrill({
    required bool? grillUnitsFahrenheit,
    required bool userChoseCelsius,
  }) =>
      phoneDisplayUnitsF(
        grillUnitsFahrenheit: grillUnitsFahrenheit,
        userChoseCelsius: userChoseCelsius,
      );

  static double displayFromF(double tempF, bool unitsFahrenheit) {
    if (unitsFahrenheit) return tempF;
    return (tempF - 32) * 5 / 9;
  }

  static double deltaDisplayFromF(double deltaF, bool unitsFahrenheit) {
    if (unitsFahrenheit) return deltaF;
    return deltaF * 5 / 9;
  }

  static String suffix(bool unitsFahrenheit) =>
      unitsFahrenheit ? 'F' : 'C';

  static String format(
    double tempF,
    bool unitsFahrenheit, {
    int decimals = 0,
    bool includeUnit = true,
  }) {
    final v = displayFromF(tempF, unitsFahrenheit);
    final text = decimals <= 0
        ? v.round().toString()
        : v.toStringAsFixed(decimals);
    if (!includeUnit) return text;
    return '$text ${suffix(unitsFahrenheit)}';
  }

  static String formatDelta(
    double deltaF,
    bool unitsFahrenheit, {
    int decimals = 0,
  }) {
    final v = deltaDisplayFromF(deltaF, unitsFahrenheit);
    final rounded = decimals <= 0 ? v.roundToDouble() : v;
    final text = decimals <= 0
        ? rounded.round().toString()
        : rounded.toStringAsFixed(decimals);
    final sign = rounded >= 0 ? '+' : '';
    return '$sign$text ${suffix(unitsFahrenheit)}';
  }

  /// Parse user entry in the active display unit; returns Fahrenheit for MQTT.
  static double? parseToF(String raw, bool unitsFahrenheit) {
    final v = double.tryParse(raw.trim());
    if (v == null || !v.isFinite) return null;
    if (unitsFahrenheit) return v;
    return v * 9 / 5 + 32;
  }
}
