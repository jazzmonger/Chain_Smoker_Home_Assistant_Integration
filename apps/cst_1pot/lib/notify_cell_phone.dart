/// Cell phone number collected during controller setup for optional notifications.
abstract final class NotifyCellPhone {
  static const description =
      'Used for optional notifications (updates, cook steps, etc)';

  /// Digits, with a leading + when the user typed one. Empty if nothing usable.
  static String normalize(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final buf = StringBuffer();
    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      if (ch == '+' && buf.isEmpty) {
        buf.write(ch);
        continue;
      }
      final code = ch.codeUnitAt(0);
      if (code >= 48 && code <= 57) buf.write(ch);
    }
    final out = buf.toString();
    if (out == '+' || out.isEmpty) return '';
    return out;
  }

  static int digitCount(String normalized) {
    var n = 0;
    for (var i = 0; i < normalized.length; i++) {
      final code = normalized.codeUnitAt(i);
      if (code >= 48 && code <= 57) n++;
    }
    return n;
  }

  /// A number is required. It needs 10 to 15 digits.
  static String? validate(String raw) {
    final n = normalize(raw);
    if (n.isEmpty) return 'Enter a cell phone number.';
    final digits = digitCount(n);
    if (digits < 10 || digits > 15) {
      return 'Enter a cell phone number with 10 to 15 digits.';
    }
    return null;
  }
}
