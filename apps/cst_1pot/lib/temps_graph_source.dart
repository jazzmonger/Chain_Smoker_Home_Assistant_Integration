/// Temps tab graph selector (persisted in [AppSetupStore]).
enum TempsGraphSource {
  chamberTemp('chamber_temp', 'Chamber Temp'),
  localMeat('local_meat', 'Local Meat Probes'),
  thermoworks('thermoworks', 'Thermoworks Probes'),
  meater('meater', 'Meater Probes'),
  fireboard('fireboard', 'Fireboard Probes'),
  typhur('typhur', 'Typhur Probes'),
  chamberError('chamber_error', 'Chamber error');

  const TempsGraphSource(this.id, this.label);

  final String id;
  final String label;

  static TempsGraphSource fromId(String? raw) {
    final s = raw?.trim() ?? '';
    for (final v in TempsGraphSource.values) {
      if (v.id == s) return v;
    }
    return TempsGraphSource.chamberTemp;
  }
}
