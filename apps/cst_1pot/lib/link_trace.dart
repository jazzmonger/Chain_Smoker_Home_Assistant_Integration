import 'package:flutter/foundation.dart';

class LinkLogLine {
  const LinkLogLine({
    required this.time,
    required this.source,
    required this.message,
  });

  final String time;
  final String source;
  final String message;
}

/// In-memory MQTT and Bluetooth lines for the Settings log window.
/// Newest line is index 0.
class LinkTrace extends ChangeNotifier {
  LinkTrace._();

  static final LinkTrace instance = LinkTrace._();

  static const maxLines = 200;

  /// Optional sink for every line (remote devlog upload).
  static void Function(LinkLogLine line)? onLine;

  final List<LinkLogLine> lines = <LinkLogLine>[];
  String? _lastMqttBody;
  String? _lastCloudBody;
  String? _lastVpnMessage;
  String? _lastBleStatusField;
  bool _routineBleUnpairedLogged = false;
  final Set<String> _bleRoutineWritesLogged = {};

  void mqtt(String message) => _add('MQTT', message);

  /// VPS cloud MQTT reader, portal sign-in, and controller cloud enable/creds.
  void cloud(String message) => _add('CLOUD', message);

  void lan(String message) => _add('LAN', message);

  void ble(String message) => _add('BLE', message);

  /// Field 15 from the status CSV — deduped; routine `BLE: unpaired` once per session.
  void bleStatus(String field15) {
    final text = field15.trim();
    if (text.isEmpty) return;
    // Truncated notify payloads can look like comma-separated numbers.
    if (text.contains(',') && !text.startsWith('BLE:')) return;
    if (text == 'BLE: unpaired') {
      if (_routineBleUnpairedLogged) return;
      _routineBleUnpairedLogged = true;
      _lastBleStatusField = text;
      ble('status $text');
      return;
    }
    if (text.contains('BLE: paired')) {
      _routineBleUnpairedLogged = false;
    }
    if (text == _lastBleStatusField) return;
    _lastBleStatusField = text;
    ble('status $text');
  }

  /// Poll-style GATT writes (`CFG STATUS`, `CFG HOST`) — log each verb once until clear.
  void bleRoutineWrite(String commandLine) {
    final line = commandLine.length > 56
        ? '${commandLine.substring(0, 52)}…'
        : commandLine;
    if (line == 'CFG STATUS' || line == 'CFG HOST') {
      if (_bleRoutineWritesLogged.contains(line)) return;
      _bleRoutineWritesLogged.add(line);
    }
    ble('write $line');
  }

  /// New GATT session — allow one routine status/host write log again.
  void bleLinkSessionReset() {
    _bleRoutineWritesLogged.clear();
    _routineBleUnpairedLogged = false;
    _lastBleStatusField = null;
  }

  void vpn(String message) {
    if (message == _lastVpnMessage) return;
    _lastVpnMessage = message;
    _add('VPN', message);
  }

  /// Phone Wi-Fi, active MQTT broker, and path policy (no dedup — each change is logged).
  void path(String message) => _add('PATH', message);

  /// Tailscale phone enroll, auth keys, TsnetUp, and grill key exchange (never deduped).
  void enroll(String message) => _add('ENROLL', message);

  /// In-app Tailscale key screen steps (keys are always masked).
  void tskey(String message) => _add('TSKEY', message);

  /// Outgoing cook command (`VPN-> ON`, `WiFi-> Temp 225`, `BLE-> Smoke mode`).
  void cmdOut(String channel, String summary) {
    _add('CMD', '$channel-> $summary', timeWithSeconds: false);
  }

  /// Skip a repeated live payload so the 1-second snapshot does not fill the window.
  void mqttMessage(String topic, String body) {
    final text = body.length > 3500 ? '${body.substring(0, 3500)}...' : body;
    final line = '$topic $text';
    if (line == _lastMqttBody) return;
    _lastMqttBody = line;
    mqtt(line);
  }

  /// Cloud telemetry on the VPS broker — same dedup as [mqttMessage].
  void cloudMessage(String topic, String body) {
    final text = body.length > 3500 ? '${body.substring(0, 3500)}...' : body;
    final line = '$topic $text';
    if (line == _lastCloudBody) return;
    _lastCloudBody = line;
    cloud(line);
  }

  void clear() {
    lines.clear();
    _lastMqttBody = null;
    _lastCloudBody = null;
    _lastVpnMessage = null;
    _lastBleStatusField = null;
    _routineBleUnpairedLogged = false;
    _bleRoutineWritesLogged.clear();
    notifyListeners();
  }

  void _add(String source, String message, {bool timeWithSeconds = true}) {
    final t = DateTime.now();
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final ss = t.second.toString().padLeft(2, '0');
    final time = timeWithSeconds ? '$hh:$mm:$ss' : '$hh:$mm';
    lines.insert(
      0,
      LinkLogLine(time: time, source: source, message: message),
    );
    if (lines.length > maxLines) {
      lines.removeRange(maxLines, lines.length);
    }
    // Every line goes to the device syslog (os_log via the Flutter engine) in
    // all build modes, so Console.app / log stream can follow it.
    // ignore: avoid_print
    print('[CST:$source] $message');
    final sink = onLine;
    if (sink != null) {
      try {
        sink(lines.first);
      } catch (_) {}
    }
    notifyListeners();
  }
}
