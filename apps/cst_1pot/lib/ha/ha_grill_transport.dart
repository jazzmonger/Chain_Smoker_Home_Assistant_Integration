import 'dart:async';

import '../grill_transport.dart';
import 'ha_grill_live_filter.dart';
import 'ha_websocket_client.dart';

/// Grill cook link via chain_smoker integration WebSocket commands.
class HaGrillTransport implements GrillTransport {
  HaGrillTransport(this._ws);

  final HaWebsocketClient _ws;
  String? _entryId;
  int? _liveSubId;
  Map<String, dynamic>? _latest;
  final _liveCtrl = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Map<String, dynamic>? get latestLive => _latest;

  @override
  Stream<Map<String, dynamic>> get liveStream => _liveCtrl.stream;

  @override
  bool get isConnected => _ws.isOpen && _entryId != null;

  void clearSnapshot() {
    _latest = null;
  }

  Future<void> selectEntry(String entryId) async {
    clearSnapshot();
    _entryId = entryId;
    _liveSubId?.let(_ws.unsubscribeEvents);
    final boundEntry = entryId;
    _liveSubId = _ws.subscribeEvents(
      'chain_smoker/subscribe_live',
      {'entry_id': entryId},
      (msg) {
        Map? event = msg['event'];
        if (event == null && msg['type'] == 'chain_smoker/live') {
          event = msg;
        }
        if (event is! Map) return;
        if (!haGrillLiveEventAccepted(
          activeEntryId: _entryId,
          subscribedEntryId: boundEntry,
          event: event,
        )) {
          return;
        }
        final rawPayload = event['payload'];
        final live = rawPayload is Map
            ? Map<String, dynamic>.from(rawPayload)
            : <String, dynamic>{};
        _latest = live;
        _liveCtrl.add(live);
      },
    );
  }

  @override
  Future<void> connect() async {
    await _ws.connect();
  }

  @override
  Future<void> close() async {
    if (_liveSubId != null) {
      _ws.unsubscribeEvents(_liveSubId!);
      _liveSubId = null;
    }
    _entryId = null;
  }

  @override
  Future<void> publishCmd(Map<String, dynamic> fields) async {
    final id = _entryId;
    if (id == null) {
      throw StateError('No grill selected');
    }
    final resp = await _ws.sendCommand(
      'chain_smoker/send_cmd',
      extra: {'entry_id': id, 'payload': fields},
    );
    final result = resp['result'];
    if (result is Map && result['success'] == true) return;
    if (resp['error'] != null) {
      final err = resp['error'];
      if (err is Map) {
        throw StateError(err['message']?.toString() ?? 'send_cmd failed');
      }
    }
    // Never report a command as sent when Home Assistant did not confirm it.
    throw StateError('Home Assistant did not confirm the command');
  }
}

extension _Let<T> on T {
  void let(void Function(T) fn) => fn(this);
}