import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_setup_store.dart';
import 'link_trace.dart';

/// Debug period: streams Link log lines to the 1-Pot portal
/// (POST /1pot/api/devlog, bearer DEVLOG_TOKEN) over normal internet.
/// Never routed through the in-app tunnel (plain dart:io HTTP).
class DevlogUploader extends ChangeNotifier {
  DevlogUploader._();

  static final DevlogUploader instance = DevlogUploader._();

  static const _url = String.fromEnvironment(
    'DEVLOG_URL',
    defaultValue: 'https://1pot.chainsmoker.net/1pot/api/devlog',
  );
  static const _token = String.fromEnvironment('DEVLOG_TOKEN');
  static const _prefKey = 'devlog_upload_enabled';
  static const _batchLines = 50;
  static const _maxBuffered = 2000;

  /// False when the build has no DEVLOG_TOKEN dart-define.
  bool get available => _token.isNotEmpty;

  bool _enabled = true;
  bool get enabled => _enabled && available;

  final List<String> _buf = <String>[];
  Timer? _timer;
  bool _sending = false;
  String _device = 'unknown';
  DateTime? _lastOk;
  String _lastError = '';

  DateTime? get lastOk => _lastOk;
  String get lastError => _lastError;

  Future<void> start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_prefKey) ?? true;
    } catch (_) {}
    try {
      _device = await AppSetupStore.loadOrCreatePhoneNodeHostname();
    } catch (_) {}
    LinkTrace.onLine = _onLine;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _flush());
    notifyListeners();
  }

  Future<void> setEnabled(bool on) async {
    _enabled = on;
    if (!on) _buf.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, on);
    } catch (_) {}
    notifyListeners();
  }

  void _onLine(LinkLogLine line) {
    if (!enabled) return;
    final t = DateTime.now();
    final ms = t.millisecond.toString().padLeft(3, '0');
    _buf.add('${line.time}.$ms [${line.source}] ${line.message}');
    if (_buf.length > _maxBuffered) {
      _buf.removeRange(0, _buf.length - _maxBuffered);
    }
    if (_buf.length >= _batchLines) unawaited(_flush());
  }

  Future<void> _flush() async {
    if (_sending || _buf.isEmpty || !enabled) return;
    _sending = true;
    final batch = List<String>.from(_buf.take(500));
    try {
      final res = await http
          .post(
            Uri.parse(_url),
            headers: {
              'Authorization': 'Bearer $_token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'device': _device, 'lines': batch}),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        _buf.removeRange(0, batch.length.clamp(0, _buf.length));
        _lastOk = DateTime.now();
        _lastError = '';
      } else {
        _lastError = 'HTTP ${res.statusCode}';
      }
    } catch (e) {
      // Not logged to LinkTrace (would feed itself); keep lines for the next try.
      _lastError = e.toString();
    } finally {
      _sending = false;
    }
  }
}
