import '../models/device_state.dart';
import '../models/esphome_entities.dart';

/// Maps `cst/cmd` JSON fields to BLE ASCII cook verbs.
abstract final class BleCookBridge {
  static const _mqttOnlyKeys = {
    'units_f',
    'theme_dark',
    'brightness_pct',
    'backlight_sleep_min',
    'tz_id',
    'relight_f',
    'chamber_cal_offset_f',
    'pellet_warn_pct',
    'pellet_empty_mm',
    'pellet_full_mm',
    'pellet_tof_enabled',
    'recipe_load',
    'factory_reset',
    'temps_slot',
    'temps_color',
    'temps_name',
    'temps_reset',
  };

  static bool canHandleOnBle(Map<String, dynamic> fields) {
    for (final key in fields.keys) {
      if (_mqttOnlyKeys.contains(key)) return false;
    }
    return fields.isNotEmpty;
  }

  static List<String> commandsFor(
    Map<String, dynamic> fields,
    DeviceState cur,
  ) {
    final out = <String>[];
    final mode = '${fields['cook_mode'] ?? ''}'.trim();
    // Heat/Smoke before Go so engage does not toggle a running cook off by mistake.
    // Mode memory can match while Go is off; firmware still needs UI 1/2 to start.
    if (mode == 'Heat' && (cur.cookMode != 'Heat' || !cur.go)) {
      out.add('UI 1');
    } else if (mode == 'Smoke' && (cur.cookMode != 'Smoke' || !cur.go)) {
      out.add('UI 2');
    }
    // UI 50 toggles Go. Heat or Smoke in this command already starts that mode.
    // A toggle after it turns a running cook off when the phone's Go bit is stale.
    final modeStartsCook = mode == 'Heat' || mode == 'Smoke';
    if (fields.containsKey('go') && !modeStartsCook) {
      final want = fields['go'] == true;
      if (want != cur.go) {
        out.add('UI 50');
      }
    }
    if (fields.containsKey('setpoint_f')) {
      final n = fields['setpoint_f'];
      final want = n is num ? n.toDouble() : double.tryParse('$n');
      if (want != null && (want - cur.setpointF).abs() >= 0.5) {
        out.add('SPF ${want.round()}');
      }
    }
    if (fields.containsKey('p_level')) {
      final want = '${fields['p_level']}'.trim();
      if (want.isNotEmpty && want != cur.pLevel) {
        out.add('PL $want');
      }
    }
    if (fields['prime_active'] == true || fields.containsKey('prime_s')) {
      if (!cur.primeActive) {
        out.add('PRIME');
      }
    } else if (fields['prime_active'] == false && cur.primeActive) {
      out.add('PRIME 0');
    }
    if (fields.containsKey('manual_auger')) {
      final want = fields['manual_auger'] == true;
      // `UI 31` flips the manual auger. A cook that is feeding is not a manual hold.
      final running = cur.manualAugerHold;
      if (want != running) {
        out.add('UI 31');
      }
    }
    if (fields.containsKey('manual_hotrod')) {
      final want = fields['manual_hotrod'] == true;
      if (want != cur.hotrodOn) {
        out.add('UI 11');
      }
    }
    if (fields.containsKey('fan_on')) {
      final want = fields['fan_on'] == true;
      if (want != cur.fanOn) {
        out.add('UI 21');
      }
    }
    if (fields['recipe_start'] == true) out.add('RCP START');
    if (fields['recipe_cancel'] == true) out.add('RCP CANCEL');
    if (fields['recipe_suspend'] == true) out.add('RCP SUSPEND');
    if (fields['recipe_resume'] == true) out.add('RCP RESUME');
    if (fields['recipe_skip'] == true) out.add('RCP SKIP');
    if (fields['recipe_continue'] == true) out.add('RCP CONTINUE');
    if (fields['recipe_ack'] == true) out.add('RCP ACK');
    final skipAt = fields['recipe_skip_at'];
    if (skipAt is num) out.add('RCP SKIPAT ${skipAt.round()}');
    final skipClear = fields['recipe_skip_clear'];
    if (skipClear is num) out.add('RCP SKCLEAR ${skipClear.round()}');
    if (fields.containsKey('door_mode')) {
      out.add(fields['door_mode'] == true ? 'DOOR 1' : 'DOOR 0');
    }
    if (fields.containsKey('resume_power_loss')) {
      out.add(fields['resume_power_loss'] == true ? 'RPL 1' : 'RPL 0');
    }
    if (fields.containsKey('resume_max_s')) {
      final n = fields['resume_max_s'];
      if (n is num) out.add('RMS ${n.round()}');
    }
    return out;
  }

  static bool deviceStateMatches(Map<String, dynamic> want, DeviceState snap) {
    for (final entry in want.entries) {
      if (entry.key == 'prime_s') {
        if (!snap.primeActive) return false;
        continue;
      }
      if (entry.key == 'factory_reset') continue;
      final need = entry.value;
      if (entry.key == 'go') {
        if (snap.go != need) return false;
      } else if (entry.key == 'cook_mode') {
        if (snap.cookMode != need) return false;
      } else if (entry.key == 'p_level') {
        if (snap.pLevel != need) return false;
      } else if (entry.key == 'setpoint_f') {
        final n = need is num ? need.toDouble() : double.tryParse('$need');
        if (n == null || (snap.setpointF - n).abs() >= 0.5) return false;
      } else if (entry.key == 'prime_active') {
        if (snap.primeActive != need) return false;
      } else if (entry.key == 'door_mode') {
        if (snap.doorMode != need) return false;
      } else if (entry.key == 'manual_auger') {
        if (snap.manualAugerHold != need) return false;
      } else if (entry.key == 'manual_hotrod') {
        if (snap.hotrodOn != need) return false;
      } else if (entry.key == 'fan_on') {
        if (snap.fanOn != need) return false;
      } else if (entry.key == 'recipe_ack_step' ||
          entry.key == 'recipe_ack_choice_n') {
        continue;
      } else if (entry.key == 'recipe_skip') {
        if (snap.recipeStatus == 'done') continue;
        final wantStep = want['recipe_ack_step'];
        final need = wantStep is num ? wantStep.toInt() : snap.recipeStep;
        if (snap.recipeStep < need) return false;
      } else if (entry.key == 'recipe_continue') {
        if (snap.recipeChoice != 'continue') return false;
        final prev = want['recipe_ack_choice_n'];
        final was = prev is num ? prev.toInt() : snap.recipeChoiceN;
        if (snap.recipeChoiceN == was) return false;
      } else if (entry.key == 'recipe_skip_at' || entry.key == 'recipe_skip_clear') {
        final step = entry.value is num ? (entry.value as num).toInt() : -1;
        if (step < 0 || step > 47) return false;
        final on = (snap.recipeSkipMask & (1 << step)) != 0;
        if (entry.key == 'recipe_skip_at' && !on) return false;
        if (entry.key == 'recipe_skip_clear' && on) return false;
      } else {
        return false;
      }
    }
    return true;
  }
}
