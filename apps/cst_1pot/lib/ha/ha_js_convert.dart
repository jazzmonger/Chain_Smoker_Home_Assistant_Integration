import 'dart:convert';

import 'ha_js_stringify_stub.dart'
    if (dart.library.js_interop) 'ha_js_stringify_web.dart' as js_stringify;

/// Convert a single `hass.connection` message result or subscription event.
abstract final class HaJsConvert {
  /// Max serialized JSON size (live MQTT payloads are small; safety net only).
  static const int maxJsonBytes = 512 * 1024;

  static dynamic toDart(dynamic raw) {
    if (raw == null) return null;
    if (raw is String || raw is num || raw is bool) return raw;
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is List) return List<dynamic>.from(raw);
    return _fromJsObject(raw);
  }

  static Map<String, dynamic>? toDartMap(dynamic raw) {
    final dart = toDart(raw);
    if (dart is Map<String, dynamic>) return dart;
    if (dart is Map) return Map<String, dynamic>.from(dart);
    return null;
  }

  static dynamic _fromJsObject(dynamic raw) {
    String? text;
    try {
      text = js_stringify.jsonStringifyJsObject(raw as Object);
    } catch (e) {
      throw HaJsConvertException(
        'Could not serialize Home Assistant message (cyclic or non-JSON object): $e',
      );
    }
    if (text == null) {
      throw HaJsConvertException(
        'JSON.stringify is only available in the web panel build.',
      );
    }
    if (text.isEmpty || text == 'undefined') {
      throw HaJsConvertException(
        'Home Assistant returned an empty or undefined JSON value.',
      );
    }
    final bytes = text.length;
    if (bytes > maxJsonBytes) {
      throw HaJsConvertException(
        'Home Assistant JSON payload too large ($bytes bytes, max $maxJsonBytes).',
      );
    }
    try {
      return jsonDecode(text);
    } catch (e) {
      throw HaJsConvertException('Invalid JSON from Home Assistant: $e');
    }
  }
}

class HaJsConvertException implements Exception {
  HaJsConvertException(this.message);
  final String message;

  @override
  String toString() => message;
}