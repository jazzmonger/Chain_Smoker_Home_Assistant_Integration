/// One controller alert carried on cst/live or a Bluetooth status line.
class CookAlert {
  const CookAlert({
    required this.id,
    required this.kind,
    required this.message,
    this.source = '',
  });

  final String id;
  final String kind;
  final String message;

  /// Controller name and MAC, so two controllers are not the same alert.
  final String source;

  /// Stable dedupe key for this cook event (run id plus step or kind).
  String get deliveryKey => source.isEmpty ? id : '$source::$id';

  /// `ALERT|<id>|<kind>|<message>`. The message may contain `|`.
  static CookAlert? parseLine(String line) {
    const prefix = 'ALERT|';
    if (!line.startsWith(prefix)) return null;
    final rest = line.substring(prefix.length);
    final a = rest.indexOf('|');
    if (a <= 0) return null;
    final b = rest.indexOf('|', a + 1);
    if (b <= a + 1) return null;
    final id = rest.substring(0, a).trim();
    final kind = rest.substring(a + 1, b).trim();
    final message = rest.substring(b + 1).trim();
    if (id.isEmpty || message.isEmpty) return null;
    return CookAlert(id: id, kind: kind, message: message);
  }

  static CookAlert? fromLive(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final kind = raw['kind']?.toString().trim() ?? '';
    final message = raw['message']?.toString().trim() ?? '';
    if (id.isEmpty || message.isEmpty) return null;
    return CookAlert(id: id, kind: kind, message: message);
  }

  /// A recipe message is only current while that recipe is running.
  /// [status] null means the controller has not reported a recipe yet.
  static bool recipeNotifyIdle({required String kind, String? status}) {
    if (kind != 'recipe') return false;
    if (status == null) return false;
    return status.trim().toLowerCase() != 'running';
  }

  /// Start can raise the first notify before the phone has `running`.
  /// Hold that alert. Do not ack it, or the later live frame cannot show it.
  static bool recipeNotifyHold({required String kind, String? status}) {
    if (kind != 'recipe' || status == null) return false;
    return status.trim().toLowerCase() == 'waiting';
  }
}
