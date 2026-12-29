import 'dart:async';
import 'dart:js_util' as js_util;

import 'package:web/web.dart' as web;

import 'ha_js_convert.dart';

/// Same-origin parent Home Assistant frontend (`home-assistant` custom element).
class HaFrontendBridge {
  HaFrontendBridge._(this._connection);

  final Object _connection;

  static String? lastProbeDetail;
  static final List<String> _probeSteps = [];

  static void _record(String step) {
    _probeSteps.add(step);
    lastProbeDetail = _probeSteps.join('; ');
  }

  static void _resetProbe() {
    _probeSteps.clear();
    lastProbeDetail = null;
  }

  /// Walk same-origin ancestors until the Home Assistant frontend document.
  ///
  /// The sidebar panel is one iframe deep. A Lovelace dashboard card is also
  /// one iframe deep. Walking ancestors keeps the same hass connection if a
  /// host page nests the panel.
  static web.Window? _haHostWindow() {
    try {
      web.Window current = web.window;
      for (var depth = 0; depth < 6; depth++) {
        final parent = current.parent;
        if (parent == null || parent == current) {
          return null;
        }
        current = parent;
        try {
          if (current.document.querySelector('home-assistant') != null) {
            return current;
          }
        } catch (e) {
          _record('ancestor document inaccessible (cross-origin?): $e');
          return null;
        }
      }
    } catch (e) {
      _record('ancestor probe exception: $e');
    }
    return null;
  }

  /// `entry_id` from a parent HA frontend route (`/chain-smoker?entry_id=…`).
  static String? entryIdFromParentSearch() {
    try {
      web.Window current = web.window;
      for (var depth = 0; depth < 6; depth++) {
        final parent = current.parent;
        if (parent == null || parent == current) return null;
        current = parent;
        final search = current.location.search;
        if (search.isEmpty) continue;
        final q = search.startsWith('?') ? search : '?$search';
        final id =
            Uri.parse('http://local$q').queryParameters['entry_id']?.trim();
        if (id != null && id.isNotEmpty) return id;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Parent iframe UI with an authenticated [hass.connection], or null.
  static HaFrontendBridge? tryFromParent() {
    _resetProbe();
    try {
      final host = _haHostWindow();
      if (host == null) {
        _record('not embedded or <home-assistant> not found in ancestors');
        return null;
      }
      final haEl = host.document.querySelector('home-assistant');
      if (haEl == null) {
        _record('parent <home-assistant> element not found');
        return null;
      }
      final hass = js_util.getProperty(haEl, 'hass');
      if (hass == null) {
        _record('parent hass object not ready');
        return null;
      }
      final connection = js_util.getProperty(hass, 'connection');
      if (connection == null) {
        _record('parent hass.connection missing');
        return null;
      }
      return HaFrontendBridge._(connection as Object);
    } catch (e) {
      _record('parent probe exception: $e');
      return null;
    }
  }

  /// Access token from parent `hass.auth` (Companion external auth).
  static Future<HaParentAuthSnapshot?> parentAuthSnapshot() async {
    _resetProbe();
    try {
      final host = _haHostWindow();
      if (host == null) {
        _record('not embedded or <home-assistant> not found in ancestors');
        return null;
      }
      final haEl = host.document.querySelector('home-assistant');
      if (haEl == null) {
        _record('parent <home-assistant> not found');
        return null;
      }
      final hass = js_util.getProperty(haEl, 'hass');
      if (hass == null) {
        _record('parent hass missing');
        return null;
      }
      final auth = js_util.getProperty(hass, 'auth');
      if (auth == null) {
        _record('parent hass.auth missing');
        return null;
      }
      final data = js_util.getProperty(auth, 'data');
      String? access;
      String? refresh;
      if (data != null) {
        access = js_util.getProperty(data, 'access_token')?.toString();
        refresh = js_util.getProperty(data, 'refresh_token')?.toString();
      }
      if (access == null || access.isEmpty) {
        _record('parent hass.auth.data.access_token empty');
        return null;
      }
      return HaParentAuthSnapshot(
        accessToken: access,
        refreshToken: refresh,
        auth: auth as Object,
      );
    } catch (e) {
      _record('parent auth probe exception: $e');
      return null;
    }
  }

  Future<dynamic> sendMessagePromise(Map<String, dynamic> message) async {
    final promise = js_util.callMethod(
      _connection,
      'sendMessagePromise',
      [js_util.jsify(message)],
    );
    final raw = await js_util.promiseToFuture(promise);
    return HaJsConvert.toDart(raw);
  }

  Future<void Function()> subscribeMessage(
    Map<String, dynamic> message,
    void Function(Map<String, dynamic> event) onEvent,
  ) async {
    final cb = js_util.allowInterop((dynamic raw) {
      if (raw == null) return;
      try {
        final map = HaJsConvert.toDartMap(raw);
        if (map != null) onEvent(map);
      } on HaJsConvertException {
        // Drop non-JSON subscription frames (must not be connection/hass refs).
      }
    });
    final promise = js_util.callMethod(
      _connection,
      'subscribeMessage',
      [cb, js_util.jsify(message)],
    );
    final unsub = await js_util.promiseToFuture(promise);
    return () {
      try {
        if (unsub is Object && unsub != null) {
          js_util.callMethod(unsub, 'call', [null]);
        }
      } catch (_) {}
    };
  }
}

class HaParentAuthSnapshot {
  HaParentAuthSnapshot({
    required this.accessToken,
    this.refreshToken,
    required this.auth,
  });

  final String accessToken;
  final String? refreshToken;
  final Object auth;

  Future<String?> refreshAccessToken() async {
    try {
      final promise = js_util.callMethod(auth, 'refreshAccessToken', const []);
      await js_util.promiseToFuture(promise);
      final data = js_util.getProperty(auth, 'data');
      if (data == null) return null;
      final access = js_util.getProperty(data, 'access_token')?.toString();
      return (access != null && access.isNotEmpty) ? access : null;
    } catch (_) {
      return null;
    }
  }
}