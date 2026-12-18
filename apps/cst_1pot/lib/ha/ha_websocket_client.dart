import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'ha_auth_tokens.dart';
import 'ha_frontend_bridge.dart';
import 'ha_js_convert.dart';

typedef HaWsMessageHandler = void Function(Map<String, dynamic> msg);

enum _HaLinkMode { parent, socket }

/// Home Assistant API client: parent `hass.connection` when embedded, else `/api/websocket`.
class HaWebsocketClient {
  HaWebsocketClient({HaAuthTokens? tokens}) : _tokens = tokens;

  HaAuthTokens? _tokens;
  HaFrontendBridge? _parentBridge;
  _HaLinkMode _mode = _HaLinkMode.socket;
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  var _msgId = 20;
  final _pending = <int, Completer<Map<String, dynamic>>>{};
  final _eventHandlers = <int, HaWsMessageHandler>{};
  final _parentUnsubs = <int, void Function()>{};
  final _parentCancelled = <int>{};
  var _disposed = false;
  Completer<void>? _authCompleter;
  String? _lastConnectFailureDetail;

  bool get isOpen =>
      !_disposed &&
      (_mode == _HaLinkMode.parent
          ? _parentBridge != null
          : _channel != null);

  String? get lastConnectFailureDetail => _lastConnectFailureDetail;

  Future<void> connect() async {
    if (_disposed) return;
    await close();
    _lastConnectFailureDetail = null;

    final parent = HaFrontendBridge.tryFromParent();
    if (parent != null) {
      _parentBridge = parent;
      _mode = _HaLinkMode.parent;
      return;
    }

    _mode = _HaLinkMode.socket;
    _tokens ??= await _resolveSocketTokens();
    if (_tokens == null) {
      _lastConnectFailureDetail = _formatConnectFailure();
      throw StateError(_lastConnectFailureDetail!);
    }

    final base = Uri.base;
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = Uri.parse('$wsScheme://${base.authority}/api/websocket');
    _authCompleter = Completer<void>();
    _channel = WebSocketChannel.connect(wsUri);
    _sub = _channel!.stream.listen(
      _onFrame,
      onError: (_) => unawaited(_reconnect()),
      onDone: () => unawaited(_reconnect()),
    );
    await _authCompleter!.future.timeout(const Duration(seconds: 15));
  }

  Future<HaAuthTokens?> _resolveSocketTokens() async {
    final storage = HaAuthTokens.fromBrowserStorage();
    if (storage != null) return storage;

    final parentAuth = await HaFrontendBridge.parentAuthSnapshot();
    if (parentAuth != null) {
      return HaAuthTokens(
        accessToken: parentAuth.accessToken,
        refreshToken: parentAuth.refreshToken,
        parentAuth: parentAuth,
      );
    }
    return null;
  }

  String _formatConnectFailure() {
    final parts = <String>[
      'Could not open a Home Assistant connection for Chain Smoker.',
      'Open the panel from the HA sidebar while signed in.',
    ];
    final parent = HaFrontendBridge.lastProbeDetail;
    if (parent != null && parent.isNotEmpty) {
      parts.add('Parent UI: $parent');
    }
    final storage = HaAuthTokens.fromBrowserStorage();
    if (storage == null) {
      parts.add(
        'Browser hassTokens: empty (normal in iOS/Android Companion external auth)',
      );
    }
    return parts.join(' ');
  }

  Future<void> close() async {
    for (final unsub in _parentUnsubs.values) {
      unsub();
    }
    _parentUnsubs.clear();
    _parentCancelled.clear();
    _parentBridge = null;
    await _sub?.cancel();
    _sub = null;
    await _channel?.sink.close();
    _channel = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(StateError('closed'));
    }
    _pending.clear();
    _eventHandlers.clear();
    _authCompleter = null;
  }

  Future<void> dispose() async {
    _disposed = true;
    await close();
  }

  Future<Map<String, dynamic>> sendCommand(
    String type, {
    Map<String, dynamic>? extra,
  }) async {
    if (_mode == _HaLinkMode.parent && _parentBridge != null) {
      final body = <String, dynamic>{'type': type, if (extra != null) ...extra};
      try {
        final result = await _parentBridge!.sendMessagePromise(body);
        return {'success': true, 'result': result};
      } on HaJsConvertException catch (err) {
        throw StateError(err.message);
      } catch (err) {
        final message = err.toString();
        throw StateError(message.isNotEmpty ? message : 'command failed');
      }
    }

    final id = _msgId++;
    final frame = <String, dynamic>{'id': id, 'type': type};
    if (extra != null) frame.addAll(extra);
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    _channel?.sink.add(jsonEncode(frame));
    final resp = await c.future.timeout(const Duration(seconds: 30));
    if (resp['success'] == false && resp['error'] != null) {
      throw StateError(resp['error']['message']?.toString() ?? 'command failed');
    }
    return resp;
  }

  int subscribeEvents(
    String commandType,
    Map<String, dynamic> commandFields,
    HaWsMessageHandler onEvent,
  ) {
    if (_mode == _HaLinkMode.parent && _parentBridge != null) {
      final id = _msgId++;
      final body = <String, dynamic>{'type': commandType, ...commandFields};
      unawaited(
        _parentBridge!.subscribeMessage(body, (event) {
          onEvent({'type': 'event', 'event': event});
        }).then((unsub) {
          if (_disposed || _parentCancelled.remove(id)) {
            unsub();
            return;
          }
          _parentUnsubs[id] = unsub;
        }),
      );
      return id;
    }

    final id = _msgId++;
    _eventHandlers[id] = onEvent;
    final frame = <String, dynamic>{'id': id, 'type': commandType}
      ..addAll(commandFields);
    _channel?.sink.add(jsonEncode(frame));
    return id;
  }

  void unsubscribeEvents(int subscriptionId) {
    final parentUnsub = _parentUnsubs.remove(subscriptionId);
    if (parentUnsub != null) {
      parentUnsub();
      return;
    }
    if (_mode == _HaLinkMode.parent && _parentBridge != null) {
      _parentCancelled.add(subscriptionId);
      return;
    }
    _eventHandlers.remove(subscriptionId);
    _channel?.sink.add(
      jsonEncode({
        'id': subscriptionId,
        'type': 'chain_smoker/unsubscribe_live',
      }),
    );
  }

  Future<void> _sendAuth() async {
    _tokens ??= await _resolveSocketTokens();
    final tokens = _tokens;
    if (tokens == null) {
      _authCompleter?.completeError(StateError(_formatConnectFailure()));
      return;
    }
    _channel?.sink.add(
      jsonEncode({'type': 'auth', 'access_token': tokens.accessToken}),
    );
  }

  Future<void> _tryRefreshAndAuth() async {
    final tokens = _tokens ?? await _resolveSocketTokens();
    if (tokens == null) {
      _authCompleter?.completeError(StateError(_formatConnectFailure()));
      return;
    }
    String? access;
    if (tokens.parentAuth != null) {
      access = await tokens.parentAuth!.refreshAccessToken();
    } else if (tokens.refreshToken != null) {
      access = await HaAuthTokens.refreshAccessToken(tokens.refreshToken!);
    }
    if (access == null) {
      _authCompleter?.completeError(
        StateError('Home Assistant auth refresh failed'),
      );
      return;
    }
    _tokens = HaAuthTokens(
      accessToken: access,
      refreshToken: tokens.refreshToken,
      parentAuth: tokens.parentAuth,
    );
    await _sendAuth();
  }

  Future<void> _reconnect() async {
    if (_disposed || _mode == _HaLinkMode.parent) return;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (_disposed) return;
    try {
      await connect();
    } catch (_) {}
  }

  void _onFrame(dynamic raw) {
    Map<String, dynamic> msg;
    try {
      msg = Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
    } catch (_) {
      return;
    }
    final type = msg['type']?.toString() ?? '';
    if (type == 'auth_required') {
      unawaited(_sendAuth());
      return;
    }
    if (type == 'auth_ok') {
      _authCompleter?.complete();
      return;
    }
    if (type == 'auth_invalid') {
      unawaited(_tryRefreshAndAuth());
      return;
    }
    final id = msg['id'];
    if (id is int) {
      if (type == 'event') {
        _eventHandlers[id]?.call(msg);
        return;
      }
      _pending.remove(id)?.complete(msg);
    }
  }
}