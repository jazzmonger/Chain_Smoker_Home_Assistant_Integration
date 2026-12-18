/// Short labels for link log outgoing/incoming cook commands.
abstract final class CookCmdSummary {
  static String fromMqttFields(Map<String, dynamic> fields) {
    if (fields.isEmpty) return 'cmd';
    if (fields.length == 1 && fields.containsKey('go')) {
      return fields['go'] == true ? 'ON' : 'OFF';
    }
    if (fields.length == 1 && fields.containsKey('cook_mode')) {
      final mode = '${fields['cook_mode']}'.trim();
      return '$mode mode';
    }
    final sp = fields['setpoint_f'] ?? fields['setpoint'];
    if (fields.length == 1 && sp is num) {
      return 'Temp ${sp.round()}';
    }
    if (fields.length == 1 && fields.containsKey('p_level')) {
      return 'P ${fields['p_level']}';
    }
    if (fields.containsKey('prime_s') || fields['prime_active'] == true) {
      return 'Prime';
    }
    if (fields.length == 1 && fields.containsKey('manual_auger')) {
      return fields['manual_auger'] == true ? 'manual auger ON' : 'manual auger OFF';
    }
    if (fields.length == 1 && fields.containsKey('manual_hotrod')) {
      return fields['manual_hotrod'] == true ? 'manual hotrod ON' : 'manual hotrod OFF';
    }
    if (fields.length == 1 && fields.containsKey('fan_on')) {
      return fields['fan_on'] == true ? 'fan ON' : 'fan OFF';
    }
    return fields.entries.map((e) => '${e.key}=${e.value}').join(' ');
  }

  static String? fromBleAscii(String ascii) {
    final c = ascii.trim();
    if (c == 'UI 50') return 'Go toggle';
    if (c == 'UI 1') return 'Heat mode';
    if (c == 'UI 2') return 'Smoke mode';
    if (c == 'PRIME') return 'prime 90 s';
    if (c.startsWith('SPF ')) {
      final n = double.tryParse(c.substring(4).trim());
      if (n != null) return 'Temp ${n.round()}';
    }
    if (c == 'UI 40' || c == 'UI 41') return 'setpoint step';
    if (c.startsWith('PL ')) return 'P ${c.substring(3).trim()}';
    if (c == 'UI 42' || c == 'UI 43') return 'p_level step';
    if (c == 'UI 31') return 'manual auger toggle';
    if (c == 'UI 11') return 'manual hotrod toggle';
    if (c == 'UI 21') return 'fan toggle';
    return null;
  }
}
