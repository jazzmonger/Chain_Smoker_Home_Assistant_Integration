import 'grill_live_merge.dart';

/// Shared `cst/live` confirmation rules for cook commands (phone MQTT + HA panel).
abstract final class CookLiveAck {
  static int tempsColorIndex(String slot) {
    switch (slot) {
      case 'chamber':
        return 0;
      case 'set':
        return 1;
      case 'fire':
        return 2;
      case 'p1':
        return 3;
      case 'p2':
        return 4;
      case 'p3':
        return 5;
      case 'p4':
        return 6;
    }
    return -1;
  }

  static bool sameHex(String a, String b) =>
      a.trim().toUpperCase() == b.trim().toUpperCase();

  static bool sameBars(String saved, String sent) {
    String norm(String raw) {
      final parts = raw.toUpperCase().split(',');
      while (parts.length < 3) {
        parts.add('');
      }
      return parts.take(3).map((p) => p.trim()).join(',');
    }

    final left = norm(saved);
    final right = norm(sent);
    if (left.replaceAll(',', '').isEmpty && right.replaceAll(',', '').isEmpty) {
      return true;
    }
    return left == right;
  }

  /// Color saves are confirmed from the saved lists. The one-shot echo uses
  /// the same `temps_bars` key, and the saved list replaces it in the snapshot.
  static bool tempsLookFieldMatches(
    Map<String, dynamic> want,
    Map<String, dynamic> snap,
    String key,
  ) {
    final slot = want['temps_slot']?.toString() ?? '';
    final colorIndex = tempsColorIndex(slot);
    final probeIndex = colorIndex >= 3 ? colorIndex - 3 : -1;
    if (key == 'temps_slot') {
      final echoed = snap['temps_slot']?.toString() ?? '';
      if (echoed.isEmpty) return colorIndex >= 0;
      return echoed == slot;
    }
    if (key == 'temps_reset') {
      if (want['temps_reset'] != true) return true;
      final colors = snap['temps_colors'];
      if (colors is! List || colorIndex < 0 || colorIndex >= colors.length) {
        return false;
      }
      return colors[colorIndex].toString().isEmpty;
    }
    if (key == 'temps_color') {
      final colors = snap['temps_colors'];
      if (colors is List && colorIndex >= 0 && colorIndex < colors.length) {
        final stored = colors[colorIndex].toString();
        if (stored.trim().isNotEmpty) {
          return sameHex(stored, '${want['temps_color']}');
        }
      }
      if (snap.containsKey('temps_color')) {
        final echoedSlot = snap['temps_slot']?.toString() ?? '';
        if (echoedSlot.isEmpty || echoedSlot == slot) {
          return sameHex('${snap['temps_color']}', '${want['temps_color']}');
        }
      }
      if (colors is! List && !snap.containsKey('temps_color')) return true;
      return false;
    }
    if (key == 'temps_name') {
      if (probeIndex < 0) return true;
      final names = snap['probe_names'];
      if (names is List && probeIndex < names.length) {
        return names[probeIndex].toString() == '${want['temps_name']}';
      }
      if (snap.containsKey('temps_name')) {
        return snap['temps_name']?.toString() == '${want['temps_name']}';
      }
      return true;
    }
    if (key == 'temps_alert') {
      if (probeIndex < 0) return true;
      final need = want['temps_alert'] == true;
      final alerts = snap['temps_alerts'];
      if (alerts is List && probeIndex < alerts.length) {
        final got = alerts[probeIndex];
        if (got is bool) return got == need;
        if (got is num) return (got != 0) == need;
        return '${got}' == (need ? '1' : '0');
      }
      if (!snap.containsKey('temps_alerts') && !snap.containsKey('temps_alert')) {
        return true;
      }
      final got = snap['temps_alert'];
      if (got is bool) return got == need;
      if (got is num) return (got != 0) == need;
      return false;
    }
    if (key == 'temps_alert_f') {
      if (probeIndex < 0) return true;
      final need = want['temps_alert_f'];
      final needN = need is num ? need.toDouble() : double.tryParse('$need');
      final raw = snap['temps_alert_f'];
      if (raw is! Map) return true;
      final got = raw['$probeIndex'];
      if (needN == null || needN < 0) return got == null;
      final g = got is num ? got.toDouble() : double.tryParse('$got');
      if (g == null) return false;
      return (g - needN).abs() < 0.5;
    }
    if (key == 'temps_bars') {
      final bars = snap['temps_bars'];
      if (bars is List && probeIndex >= 0 && probeIndex < bars.length) {
        return sameBars(bars[probeIndex].toString(), '${want['temps_bars']}');
      }
      return sameBars(snap['temps_bars']?.toString() ?? '', '${want['temps_bars']}');
    }
    return false;
  }

  static bool matchesCommandFields(
    Map<String, dynamic> want,
    Map<String, dynamic> snap,
  ) {
    for (final entry in want.entries) {
      if (entry.key == 'prime_s') {
        if (snap['prime_active'] != true) return false;
        continue;
      }
      if (entry.key == 'meat_probe') {
        continue;
      }
      if (entry.key == 'name' || entry.key == 'a' || entry.key == 'b' || entry.key == 'c') {
        if (want.containsKey('meat_probe_curve')) continue;
      }
      if (entry.key == 'meat_probe_curve') {
        if (!meatProbeCurveCommandMatches(want, snap)) return false;
        continue;
      }
      if (entry.key == 'slot' && want.containsKey('meat_cal_name')) {
        continue;
      }
      if (entry.key == 'meat_cal_name') {
        if (!meatCalNameCommandMatches(want, snap)) return false;
        continue;
      }
      if (entry.key == 'meat_probe_on' ||
          entry.key == 'meat_probe_cal_f' ||
          entry.key == 'meat_probe_profile') {
        final idxRaw = want['meat_probe'];
        final idx = idxRaw is num ? idxRaw.toInt() - 1 : -1;
        final key = entry.key == 'meat_probe_on'
            ? 'meat_probe_en'
            : entry.key;
        final arr = snap[key];
        if (arr is! List || idx < 0 || idx >= arr.length) return false;
        final got = arr[idx];
        final need = entry.value;
        if (need is bool) {
          final on = got == true || got == 1 || got == '1';
          if (on != need) return false;
          continue;
        }
        if (need is num) {
          final g = got is num ? got.toDouble() : double.tryParse('$got');
          if (g == null || (g - need.toDouble()).abs() >= 0.5) return false;
          continue;
        }
        return false;
      }
      if (entry.key == 'temps_slot' ||
          entry.key == 'temps_color' ||
          entry.key == 'temps_name' ||
          entry.key == 'temps_bars' ||
          entry.key == 'temps_alert' ||
          entry.key == 'temps_alert_f' ||
          entry.key == 'temps_reset') {
        if (!tempsLookFieldMatches(want, snap, entry.key)) return false;
        continue;
      }
      if (entry.key == 'factory_reset') continue;
      if (entry.key == 'temps_slot' ||
          entry.key == 'temps_color' ||
          entry.key == 'temps_name' ||
          entry.key == 'temps_reset') {
        if (!snap.containsKey(entry.key)) continue;
      }
      if (entry.key == 'temps_color') {
        final got = snap[entry.key]?.toString().trim().toUpperCase();
        final need = entry.value?.toString().trim().toUpperCase();
        if (got != need) return false;
        continue;
      }
      if (entry.key == 'recipe_load') continue;
      if (entry.key == 'recipe_ack_step' || entry.key == 'recipe_ack_choice_n') {
        continue;
      }
      if (entry.key == 'recipe_start' ||
          entry.key == 'recipe_cancel' ||
          entry.key == 'recipe_suspend' ||
          entry.key == 'recipe_resume' ||
          entry.key == 'recipe_skip' ||
          entry.key == 'recipe_continue' ||
          entry.key == 'recipe_skip_at' ||
          entry.key == 'recipe_skip_clear') {
        final r = snap['recipe'];
        final st = r is Map ? '${r['status'] ?? ''}' : '';
        final held = r is Map && r['suspended'] == true;
        if (entry.key == 'recipe_start') {
          if (st != 'running' && st != 'done' && st != 'completed') return false;
        } else if (entry.key == 'recipe_suspend') {
          if (st != 'running' || !held) return false;
        } else if (entry.key == 'recipe_resume') {
          if (st != 'running' || held) return false;
        } else if (entry.key == 'recipe_skip') {
          if (st == 'completed' || st == 'done') {
            continue;
          }
          final step = r is Map ? r['step_index'] : null;
          final wantStep = want['recipe_ack_step'];
          final got = step is num ? step.toInt() : -1;
          final need = wantStep is num ? wantStep.toInt() : got + 1;
          if (got < need) return false;
        } else if (entry.key == 'recipe_continue') {
          if (r is! Map || '${r['choice'] ?? ''}' != 'continue') return false;
          final n = r['choice_n'];
          final prev = want['recipe_ack_choice_n'];
          final got = n is num ? n.toInt() : -1;
          final was = prev is num ? prev.toInt() : got;
          if (got == was) return false;
        } else if (entry.key == 'recipe_skip_at' || entry.key == 'recipe_skip_clear') {
          final mask =
              r is Map && r['skip_mask'] is num ? (r['skip_mask'] as num).toInt() : 0;
          final step = entry.value is num ? (entry.value as num).toInt() : -1;
          if (step < 0 || step > 47) return false;
          final on = (mask & (1 << step)) != 0;
          if (entry.key == 'recipe_skip_at' && !on) return false;
          if (entry.key == 'recipe_skip_clear' && on) return false;
        } else if (st == 'waiting' || st == 'running') {
          return false;
        }
        continue;
      }
      final got = snap[entry.key];
      final need = entry.value;
      if (need is num) {
        final g = got is num ? got.toDouble() : double.tryParse('$got');
        if (g == null || (g - need.toDouble()).abs() >= 0.5) return false;
        continue;
      }
      if (need is bool) {
        if (got is bool) {
          if (got != need) return false;
          continue;
        }
        if (got is num) {
          if ((got != 0) != need) return false;
          continue;
        }
        if (got is String) {
          final g = got.toLowerCase();
          final n = need ? 'true' : 'false';
          if (g != n && g != (need ? '1' : '0')) return false;
          continue;
        }
        return false;
      }
      if (need is String) {
        if (got?.toString() != need) return false;
        continue;
      }
      if (got != need) return false;
    }
    return true;
  }
}