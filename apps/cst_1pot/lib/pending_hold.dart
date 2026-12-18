import 'dart:convert';

/// Holds a value the user just set until the controller echoes it back.
///
/// Live state arrives about once a second. Without a hold, a value typed or
/// toggled by the user is overwritten by the old live value until the
/// controller has applied the change. A hold ends when the live value matches
/// or when [holdFor] passes (the controller refused the change or never
/// answered), after which live state wins again.
class PendingHold {
  PendingHold({
    this.holdFor = const Duration(seconds: 8),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration holdFor;
  final DateTime Function() _now;
  final _held = <String, _Held>{};

  bool get isEmpty => _held.isEmpty;
  bool isHeld(String key) => _held.containsKey(key);

  /// Start holding [value] for [key].
  void hold(String key, Object? value) {
    _held[key] = _Held(value, _now().add(holdFor));
  }

  void holdAll(Map<String, dynamic> fields) {
    fields.forEach(hold);
  }

  void release(String key) => _held.remove(key);

  void releaseAll(Iterable<String> keys) {
    for (final k in keys) {
      _held.remove(k);
    }
  }

  /// The value to show for [key]: the held value while the hold lasts, else
  /// [live]. Releases the hold when [live] matches it or the time is up.
  Object? resolve(String key, Object? live) {
    final h = _held[key];
    if (h == null) return live;
    if (valuesMatch(h.value, live) || !_now().isBefore(h.until)) {
      _held.remove(key);
      return live;
    }
    return h.value;
  }

  /// [live] with every held key replaced by its held value. Echoed or expired
  /// holds are released first.
  Map<String, dynamic> overlay(Map<String, dynamic> live) {
    if (_held.isEmpty) return live;
    final out = Map<String, dynamic>.from(live);
    for (final key in _held.keys.toList()) {
      final shown = resolve(key, live[key]);
      if (_held.containsKey(key)) out[key] = shown;
    }
    return out;
  }

  static bool valuesMatch(Object? a, Object? b) {
    if (a == null || b == null) return false;
    if (a is num && b is num) {
      return (a - b).abs() <= 0.05;
    }
    if (a is bool && b is num) return a == (b != 0);
    if (a is num && b is bool) return (a != 0) == b;
    if (a is List || a is Map || b is List || b is Map) {
      try {
        return jsonEncode(a) == jsonEncode(b);
      } catch (_) {
        return false;
      }
    }
    return a == b;
  }
}

class _Held {
  _Held(this.value, this.until);
  final Object? value;
  final DateTime until;
}

/// Editable text field fed by live state: the live value must not overwrite
/// what the user is typing, or what they just applied, until the controller
/// echoes it.
class FieldSyncGuard {
  FieldSyncGuard({Duration holdFor = const Duration(seconds: 8), DateTime Function()? now})
      : _hold = PendingHold(holdFor: holdFor, now: now);

  final PendingHold _hold;
  final _dirty = <String>{};
  final _focused = <String>{};

  void edited(String id) => _dirty.add(id);
  void focus(String id, bool has) {
    if (has) {
      _focused.add(id);
    } else {
      _focused.remove(id);
    }
  }

  /// Apply succeeded: stop calling the field dirty, hold [value] until echoed.
  void applied(String id, Object? value) {
    _dirty.remove(id);
    _hold.hold(id, value);
  }

  bool isDirty(String id) => _dirty.contains(id);

  /// True when the field may be rewritten from [live] now.
  bool shouldSync(String id, Object? live) {
    if (_focused.contains(id) || _dirty.contains(id)) return false;
    if (!_hold.isHeld(id)) return true;
    _hold.resolve(id, live);
    return !_hold.isHeld(id);
  }

  /// Switch value: the applied value until the controller echoes it.
  Object? shown(String id, Object? live) => _hold.resolve(id, live);
}