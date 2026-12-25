import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'grill_live_merge.dart';
import 'grill_mqtt_config.dart';
import 'link_trace.dart';
import 'tailnet_host.dart';

/// Raw MQTT 3.1.1 session to the broker on the controller.
/// Connect, subscribe, and publish share one socket. Not the VPS broker.
/// LAN credentials default to `chainsmoker` / `smokestuff` (consumer product).
class GrillMqtt {
  GrillMqtt({
    required this.onLive,
    this.onAlert,
    this.onSessionLost,
    this.cmdHold,
    this.traceAsCloud = false,
    String? username,
    String? password,
  })  : _username = username ?? '',
        _password = password ?? '';

  final void Function(Map<String, dynamic> live) onLive;

  /// Retained recipe / fire alert on [alertTopic]. The text is the JSON object.
  final void Function(String text)? onAlert;

  /// Fired once when a live session is closed by the broker or the network.
  final void Function()? onSessionLost;

  /// True while controller setup owns the unit. [publishCmd] sends nothing
  /// during that time. The session and live telemetry are not affected.
  final bool Function()? cmdHold;

  /// When true, lines go to the Link log CLOUD filter (VPS telemetry reader).
  final bool traceAsCloud;

  static const port = 1883;
  static const liveTopic = 'cst/live';
  static const alertTopic = 'cst/alert';
  static const cmdTopic = 'cst/cmd';
  /// On-grill LAN MQTT login (current product default; same as MQTT Explorer).
  static const lanUsername = 'chainsmoker';
  static const lanPassword = 'smokestuff';

  /// MQTT 3.1.1 CONNACK: bad user name or bad password.
  static bool isAuthRejectedCode(int code) => code == 4 || code == 5;

  String _username;
  String _password;

  void setCredentials(String username, String password) {
    _username = username.trim();
    _password = password;
  }

  bool get hasCredentials => _username.isNotEmpty && _password.isNotEmpty;

  void applyDefaultLanLogin() {
    if (!GrillMqttConfig.useDefaultLanLogin) return;
    _username = lanUsername;
    _password = lanPassword;
  }

  Socket? _socket;
  StreamSubscription<List<int>>? _sub;
  Timer? _ping;
  Timer? _liveNotify;
  Completer<void>? _ready;
  final List<int> _rx = [];
  var _session = false;

  /// When the current MQTT session got its CONNACK (quiet-broker grace).
  DateTime? sessionSince;
  var _packetId = 1;
  var _gen = 0;
  String _boundHost = '';
  String _clientId = '';
  Map<String, dynamic>? live;

  /// When the sender last published while this session was subscribed. A
  /// stored (retained) copy the broker hands out on subscribe does not count.
  DateTime? lastFreshPublishAt;

  /// MQTT 3.1.1 PUBLISH fixed header: bit 0 is the retain flag.
  static bool publishIsRetained(int fixedHeader) => (fixedHeader & 0x01) != 0;

  /// Topics this session is subscribed to. A controller switch replaces them.
  final Set<String> _subscriptions = {};

  Set<String> get subscribedTopics => Set<String>.unmodifiable(_subscriptions);

  /// Grill LAN MQTT client id (stable per phone; set before [connect]).
  void bindClientId(String clientId) {
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) return;
    _clientId = trimmed;
  }

  bool get isConnected => _session && _socket != null;

  void _trace(String message) {
    if (traceAsCloud) {
      LinkTrace.instance.cloud(message);
    } else {
      LinkTrace.instance.mqtt(message);
    }
  }

  void _traceMessage(String topic, String body) {
    if (traceAsCloud) {
      LinkTrace.instance.cloudMessage(topic, body);
    } else {
      LinkTrace.instance.mqttMessage(topic, body);
    }
  }

  /// Address this socket was opened to. Empty when the session is down.
  String get boundHost => _boundHost;

  /// Where the TCP socket opens. [tunnelPort] dials loopback bridge to tailnet.
  static (Object host, int port) socketTarget(
    String logicalHost, {
    int? tunnelPort,
  }) {
    if (tunnelPort != null && tunnelPort > 0) {
      return (InternetAddress.loopbackIPv4, tunnelPort);
    }
    return (logicalHost, port);
  }

  /// One socket. The controller publishes status on it, and the phone publishes
  /// commands on it. A second connection is not opened for writes.
  Future<void>? _connectInflight;

  Future<void> connect(
    String host, {
    int? tunnelPort,
    int? port,
    bool tls = false,
    String? subscribeTopic,
    List<String> extraSubscribeTopics = const [],
    Duration? socketTimeout,
    Duration? connackTimeout,
  }) async {
    final viaTunnel = tunnelPort != null && tunnelPort > 0;
    final raw = host.trim();
    // One dial. Waiters that wake after a failed attempt must not each open
    // a socket, and a live session is never torn down to "reconnect" it.
    while (true) {
      if (isConnected && !viaTunnel) return;
      if (viaTunnel && isConnected && (_boundHost == raw || _boundHost.isEmpty)) {
        return;
      }
      final inflight = _connectInflight;
      if (inflight != null) {
        try {
          await inflight;
        } catch (_) {}
        continue;
      }
      final gate = Completer<void>();
      _connectInflight = gate.future;
      try {
        final target = viaTunnel ? raw : (await _ipv4(host) ?? raw);
        if (!viaTunnel && !_isIpv4(target)) {
          throw Exception('Controller MQTT needs an IPv4 address');
        }
        if (isConnected) return;
        await _connectOnce(
          target,
          viaTunnel: viaTunnel,
          tunnelPort: tunnelPort,
          port: port,
          tls: tls,
          subscribeTopic: subscribeTopic,
          extraSubscribeTopics: extraSubscribeTopics,
          socketTimeout: socketTimeout,
          connackTimeout: connackTimeout,
        );
        return;
      } catch (e, st) {
        if (!gate.isCompleted) gate.completeError(e, st);
        rethrow;
      } finally {
        if (!gate.isCompleted) gate.complete();
        if (identical(_connectInflight, gate.future)) _connectInflight = null;
      }
    }
  }

  Future<void> _connectOnce(
    String target, {
    required bool viaTunnel,
    int? tunnelPort,
    int? port,
    bool tls = false,
    String? subscribeTopic,
    List<String> extraSubscribeTopics = const [],
    Duration? socketTimeout,
    Duration? connackTimeout,
  }) async {
    if (isConnected) return;
    final gen = ++_gen;
    _failReady();
    if (_socket != null && !_session) {
      await _releaseSocket();
    }
    if (isConnected || gen != _gen) return;
    final dialPort = port ?? GrillMqtt.port;
    final dial = tls
        ? (target, dialPort)
        : socketTarget(
            target,
            tunnelPort: tunnelPort,
          );
    final tailnetPeer = TailnetHost.isTailnetIpv4(target);
    // In-app tunnel: the socket is loopback (instant) and the native bridge has
    // already waited for the grill peer, so 20 s for CONNACK is plenty (the old
    // 90 s mostly masked dead pre-dialed sockets). The caller retries once.
    final sockWait = socketTimeout ??
        (viaTunnel
            ? const Duration(seconds: 5)
            : tailnetPeer
                ? const Duration(seconds: 90)
                : const Duration(seconds: 8));
    final ackWait = connackTimeout ??
        (viaTunnel
            ? const Duration(seconds: 20)
            : tailnetPeer
                ? const Duration(seconds: 90)
                : const Duration(seconds: 8));
    final targetPort = port ?? (tls ? 8884 : GrillMqtt.port);
    _trace(
      viaTunnel
          ? 'connect $target:$targetPort via tunnel 127.0.0.1:$tunnelPort'
          : 'connect $target:$targetPort${tls ? ' (TLS)' : ''}',
    );
    if (traceAsCloud) {
      _trace('login user=${_username.isEmpty ? "(none)" : _username}');
    }
    late final Socket socket;
    try {
      if (tls) {
        socket = await SecureSocket.connect(
          dial.$1,
          dial.$2,
          timeout: sockWait,
          onBadCertificate: (cert) => dial.$1 == target,
        );
      } else {
        socket = await Socket.connect(
          dial.$1,
          dial.$2,
          timeout: sockWait,
        );
      }
    } catch (e) {
      _trace('connect $target failed: $e');
      rethrow;
    }
    if (gen != _gen) {
      socket.destroy();
      return;
    }
    _boundHost = target;
    _socket = socket;
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    final ready = Completer<void>();
    _ready = ready;
    _sub = socket.listen(
      (data) {
        if (gen != _gen) return;
        _ingest(data);
      },
      onError: (Object e) {
        if (gen != _gen) return;
        final wasUp = _session;
        _session = false;
        _trace('MQTT error $target: $e');
        _failReady();
        if (wasUp) onSessionLost?.call();
      },
      onDone: () {
        if (gen != _gen) return;
        final wasUp = _session;
        _session = false;
        _trace('MQTT closed $target');
        if (traceAsCloud) {
          LinkTrace.instance.cloud('session closed ($target)');
        } else {
          LinkTrace.instance.path('LAN MQTT closed ($target)');
        }
        _failReady();
        if (wasUp) onSessionLost?.call();
      },
    );
    socket.add(_connectPacket());
    unawaited(socket.flush().catchError((_) {}));
    try {
      await ready.future.timeout(ackWait);
    } on TimeoutException {
      if (gen == _gen) await _releaseSocket();
      throw Exception(
        'Controller MQTT timed out on $target (no CONNACK in ${ackWait.inSeconds}s — '
        'Tailscale relay can be slow; keep Tailscale app on)',
      );
    } on Exception catch (e) {
      if (gen == _gen) await _releaseSocket();
      rethrow;
    } catch (_) {
      if (gen == _gen) await _releaseSocket();
      throw Exception(
        'Controller MQTT timed out on $target (no CONNACK — check VPN path and LAN MQTT)',
      );
    }
    if (gen != _gen || _socket == null) return;
    final subTopic = (subscribeTopic == null || subscribeTopic.isEmpty)
        ? liveTopic
        : subscribeTopic;
    final topics = <String>[subTopic, ...extraSubscribeTopics];
    if (subTopic == liveTopic && !topics.contains(alertTopic)) {
      topics.add(alertTopic);
    }
    _subscriptions.clear();
    for (final topic in topics) {
      if (topic.isEmpty) continue;
      _socket!.add(_subscribePacket(topic));
      _subscriptions.add(topic);
    }
    await _socket!.flush();
    _trace('subscribed ${topics.join(', ')}');
    _ping?.cancel();
    // Keepalive is 60 s (broker cap). Ping every 20 s so a late timer still lands
    // inside the broker's 90 s deadline.
    _ping = Timer.periodic(const Duration(seconds: 20), (_) {
      if (gen != _gen || !_session) return;
      unawaited(_write(const [0xC0, 0x00]));
    });
  }

  /// Ends the in-flight [connect] waiters without sending DISCONNECT (socket
  /// already torn down by [_releaseSocket] / [close]).
  void _clearConnectInflight() {
    _connectInflight = null;
  }

  /// Replace this session's subscriptions.
  ///
  /// Cloud telemetry uses one controller topic. Subscribing to the next
  /// controller without unsubscribing kept the previous controller's retained
  /// `probes/cloud` (Meater and the other integrations) on the new one.
  Future<void> resubscribeTopics(List<String> topics) async {
    final socket = _socket;
    if (!isConnected || socket == null) return;
    final next = <String>{};
    for (final topic in topics) {
      final t = topic.trim();
      if (t.isNotEmpty) next.add(t);
    }
    final drop = _subscriptions.difference(next);
    for (final topic in drop) {
      socket.add(_unsubscribePacket(topic));
    }
    for (final topic in next.difference(_subscriptions)) {
      socket.add(_subscribePacket(topic));
    }
    await socket.flush();
    _subscriptions
      ..clear()
      ..addAll(next);
    if (drop.isNotEmpty) {
      live?.remove('probes_cloud');
    }
    _trace('resubscribed ${next.join(', ')} dropped ${drop.join(', ')}');
  }

  /// Re-send SUBSCRIBE on an existing session (retained cst/live after a quiet socket).
  Future<void> resubscribeLive({List<String> extraTopics = const []}) async {
    final socket = _socket;
    if (!isConnected || socket == null) return;
    final topics = <String>[liveTopic, alertTopic, ...extraTopics];
    for (final topic in topics) {
      if (topic.isEmpty) continue;
      socket.add(_subscribePacket(topic));
      _subscriptions.add(topic);
    }
    await socket.flush();
    _trace('resubscribed ${topics.join(', ')}');
  }

  Future<void> publishCmd(Map<String, dynamic> fields) async {
    if (cmdHold?.call() == true) {
      _trace(
        'cmd held, controller setup is running: ${fields.keys.join(',')}',
      );
      throw Exception('Controller setup is running');
    }
    final socket = _socket;
    if (!isConnected || socket == null) {
      throw Exception('Controller MQTT is not connected');
    }
    final payload = jsonEncode(fields);
    socket.add(_publishPacket(cmdTopic, utf8.encode(payload)));
    await socket.flush();
    _trace('publish $cmdTopic $payload');
  }

  /// MQTT payload JSON. Firmware used to cut `cst/live` at 1023 bytes, so a
  /// trailing incomplete field is dropped and the object is closed.
  static Map<String, dynamic>? decodeJsonObject(String text) {
    final trimmed = text.trim();
    if (!trimmed.startsWith('{')) return null;
    Map<String, dynamic>? parse(String raw) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
      return null;
    }

    final whole = parse(trimmed);
    if (whole != null) return whole;
    var end = trimmed.length;
    while (end > 1) {
      final comma = trimmed.lastIndexOf(',', end - 1);
      if (comma <= 0) break;
      final closed = parse('${trimmed.substring(0, comma)}}');
      if (closed != null) return closed;
      end = comma;
    }
    return null;
  }

  /// Fold one broker publish into the session snapshot.
  /// `telemetry/mode` is `off`, `hold`, or `smoke_all`. Those are not the
  /// cook-mode names `Heat` and `Smoke`.
  static Map<String, dynamic> foldPublish(
    Map<String, dynamic>? live,
    String topic,
    String text,
  ) {
    final trimmed = text.trim();
    if (trimmed.startsWith('{') &&
        (topic == liveTopic || topic.endsWith('/telemetry/live'))) {
      final decoded = decodeJsonObject(trimmed);
      if (decoded != null) return decoded;
    }
    final next = <String, dynamic>{...?live};
    if (trimmed.startsWith('{')) {
      final decoded = decodeJsonObject(trimmed);
      if (decoded != null) {
        if (topic.endsWith('/telemetry/probes/cloud')) {
          next['probes_cloud'] = decoded;
          return next;
        }
        if (topic.endsWith('/telemetry/probes/local')) {
          next['probes_local'] = decoded;
          return next;
        }
        next.addAll(decoded);
        if (topic.endsWith('/telemetry/actuators') &&
            !decoded.containsKey('alert')) {
          next.remove('alert');
        }
        return next;
      }
      return next;
    }
    if (topic.endsWith('/mode') && trimmed.isNotEmpty) {
      next['mode'] = trimmed;
      switch (trimmed) {
        case 'hold':
          next['go'] = true;
          next['cook_mode'] = 'Heat';
        case 'smoke_all':
          next['go'] = true;
          next['cook_mode'] = 'Smoke';
        case 'off':
          next['go'] = false;
        case 'Heat':
        case 'Smoke':
          next['cook_mode'] = trimmed;
      }
    }
    return next;
  }

  static int _tempsColorIndex(String slot) {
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

  static bool _sameHex(String a, String b) =>
      a.trim().toUpperCase() == b.trim().toUpperCase();

  static bool _sameBars(String saved, String sent) {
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

  bool matches(Map<String, dynamic> want) {
    final snap = live;
    if (snap == null) {
      return false;
    }
    return matchesAgainst(want, snap);
  }

  /// Color saves are confirmed from the saved lists. The one-shot echo uses
  /// the same `temps_bars` key, and the saved list replaces it in the snapshot.
  bool _tempsLookMatches(
    Map<String, dynamic> want,
    Map<String, dynamic> snap,
    String key,
  ) {
    final slot = want['temps_slot']?.toString() ?? '';
    final colorIndex = _tempsColorIndex(slot);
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
          return _sameHex(stored, '${want['temps_color']}');
        }
      }
      if (snap.containsKey('temps_color')) {
        final echoedSlot = snap['temps_slot']?.toString() ?? '';
        if (echoedSlot.isEmpty || echoedSlot == slot) {
          return _sameHex('${snap['temps_color']}', '${want['temps_color']}');
        }
      }
      if (colors is! List && !snap.containsKey('temps_color')) return true;
      return false;
    }
    if (key == 'temps_name') {
      // Chamber, set, and fire have no stored name.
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
        return _sameBars(bars[probeIndex].toString(), '${want['temps_bars']}');
      }
      return _sameBars(snap['temps_bars']?.toString() ?? '', '${want['temps_bars']}');
    }
    return false;
  }

  bool matchesAgainst(Map<String, dynamic> want, Map<String, dynamic> snap) {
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
        if (!_tempsLookMatches(want, snap, entry.key)) return false;
        continue;
      }
      if (entry.key == 'factory_reset') continue;
      // A controller image that does not report Temps colors has no key.
      // Once status includes temps_slot, the color and name must match.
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
      // The controller only fetches on a load. The recipe shows up later.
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
          final mask = r is Map && r['skip_mask'] is num ? (r['skip_mask'] as num).toInt() : 0;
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

  void _ingest(List<int> data) {
    _rx.addAll(data);
    while (true) {
      final packet = _popPacket();
      if (packet == null) return;
      final type = packet[0] & 0xF0;
      if (type == 0x20) {
        _onConnAck(packet);
      } else if (type == 0x30) {
        _onPublish(packet);
      } else if (type == 0x40 || type == 0x90 || type == 0xD0) {
        // PUBACK, SUBACK, PINGRESP — no action.
      }
    }
  }

  /// True only for a well-formed MQTT 3.1.1 CONNACK (4 bytes, return code 0–5).
  bool _isValidConnAck(List<int> packet, List<int> body) {
    if (packet.length != 4 || body.length != 2) return false;
    if (body[0] != 0) return false;
    return body[1] <= 5;
  }

  void _onConnAck(List<int> packet) {
    final body = _body(packet);
    final ready = _ready;
    final handshake = ready != null && !ready.isCompleted;
    if (body == null || body.length < 2 || !_isValidConnAck(packet, body)) {
      // Framing slipped (JSON on cst/live often has 0x20 spaces); never treat as
      // a broker reject or clear an established session.
      if (handshake) {
        _trace(
          'connack garbled (packet ${packet.length} bytes); retry connect',
        );
        _failReady();
      }
      return;
    }
    final code = body[1];
    if (code != 0) {
      if (!handshake) return;
      _session = false;
      _trace('connack rejected code=$code user=$_username');
      if (!ready.isCompleted) {
        ready.completeError(
          Exception(
            traceAsCloud
                ? 'Cloud MQTT login rejected (code $code) for '
                    '${_username.isEmpty ? "an empty user" : _username}. '
                    'The VPS read login is not the controller local login.'
                : 'MQTT login rejected (code $code). '
                    'LAN MQTT uses username chainsmoker and password smokestuff (MQTT 3.1.1).',
          ),
        );
      }
      return;
    }
    if (!handshake) return;
    _session = true;
    sessionSince = DateTime.now();
    _trace(
      'connected ${_boundHost.isEmpty ? '' : _boundHost}'.trim(),
    );
    if (!ready.isCompleted) ready.complete();
  }

  void _onPublish(List<int> packet) {
    final body = _body(packet);
    if (body == null || body.length < 2) return;
    final topicLen = (body[0] << 8) | body[1];
    if (body.length < 2 + topicLen) return;
    final topic = utf8.decode(
      body.sublist(2, 2 + topicLen),
      allowMalformed: true,
    );
    var offset = 2 + topicLen;
    final qos = (packet[0] >> 1) & 0x03;
    if (qos > 0) offset += 2;
    if (offset > body.length) return;
    final text = utf8.decode(body.sublist(offset), allowMalformed: true).trim();
    if (topic == alertTopic) {
      if (text.startsWith('{')) onAlert?.call(text);
      return;
    }
    if (!publishIsRetained(packet[0])) {
      lastFreshPublishAt = DateTime.now();
    }
    _traceMessage(topic, text);
    final folded = foldPublish(live, topic, text);
    final isLiveSnapshot =
        topic == liveTopic || topic.endsWith('/telemetry/live');
    if (isLiveSnapshot) {
      live = folded;
      _queueLiveNotify();
      return;
    }
    if (identical(folded, live) || _sameSnap(folded, live)) return;
    live = folded;
    _queueLiveNotify();
  }

  /// One UI callback per burst. The socket callback only stores the snapshot.
  /// The timer reads the latest copy, so a paint storm cannot stall MQTT reads.
  void _queueLiveNotify() {
    if (_liveNotify != null) return;
    _liveNotify = Timer(const Duration(milliseconds: 150), () {
      _liveNotify = null;
      if (!_session) return;
      final snap = live;
      if (snap == null) return;
      onLive(Map<String, dynamic>.from(snap));
    });
  }

  static bool _sameSnap(Map<String, dynamic> a, Map<String, dynamic>? b) {
    if (b == null || a.length != b.length) return false;
    for (final key in a.keys) {
      if (a[key] != b[key]) return false;
    }
    return true;
  }

  List<int>? _popPacket() {
    if (_rx.length < 2) return null;
    var index = 1;
    var multiplier = 1;
    var length = 0;
    while (index < _rx.length) {
      final byte = _rx[index];
      length += (byte & 0x7F) * multiplier;
      index++;
      if (byte & 0x80 == 0) {
        final total = index + length;
        if (_rx.length < total) return null;
        final packet = _rx.sublist(0, total);
        _rx.removeRange(0, total);
        return packet;
      }
      multiplier *= 128;
      if (multiplier > 128 * 128 * 128 * 128) {
        _rx.clear();
        return null;
      }
    }
    return null;
  }

  List<int>? _body(List<int> packet) {
    var index = 1;
    while (index < packet.length) {
      final continued = packet[index] & 0x80 != 0;
      index++;
      if (!continued) return packet.sublist(index);
    }
    return null;
  }

  List<int> _connectPacket() {
    final clientId = _clientId.isNotEmpty
        ? _clientId
        : 'cst-iphone-${Random().nextInt(0xFFFFFF).toRadixString(16)}';
    return _packet(
      0x10,
      encodeConnect(
        clientId: clientId,
        username: _username,
        password: _password,
      ),
    );
  }

  /// MQTT 3.1.1 CONNECT body with username and password.
  static List<int> encodeConnect({
    required String clientId,
    required String username,
    required String password,
  }) {
    List<int> field(String value) {
      final bytes = utf8.encode(value);
      return [bytes.length >> 8, bytes.length & 0xFF, ...bytes];
    }

    return [
      0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, // MQTT
      0x04, // 3.1.1
      0xC2, // username, password, clean session
      0x00, 0x3C, // keepalive 60s (broker max). Broker drops the session at 90s.
      ...field(clientId),
      ...field(username),
      ...field(password),
    ];
  }

  List<int> _subscribePacket(String topic) {
    final id = _packetId;
    _packetId = _packetId == 0xFFFF ? 1 : _packetId + 1;
    final name = utf8.encode(topic);
    return _packet(0x82, [
      id >> 8,
      id & 0xFF,
      name.length >> 8,
      name.length & 0xFF,
      ...name,
      0x00,
    ]);
  }

  List<int> _unsubscribePacket(String topic) {
    final id = _packetId;
    _packetId = _packetId == 0xFFFF ? 1 : _packetId + 1;
    final name = utf8.encode(topic);
    return _packet(0xA2, [
      id >> 8,
      id & 0xFF,
      name.length >> 8,
      name.length & 0xFF,
      ...name,
    ]);
  }

  List<int> _publishPacket(String topic, List<int> payload) {
    final name = utf8.encode(topic);
    return _packet(0x30, [
      name.length >> 8,
      name.length & 0xFF,
      ...name,
      ...payload,
    ]);
  }

  List<int> _packet(int type, List<int> body) {
    return [type, ..._encodedLength(body.length), ...body];
  }

  List<int> _encodedLength(int length) {
    final bytes = <int>[];
    var value = length;
    do {
      var byte = value % 128;
      value ~/= 128;
      if (value > 0) byte |= 0x80;
      bytes.add(byte);
    } while (value > 0);
    return bytes;
  }

  static bool _isIpv4(String host) {
    return InternetAddress.tryParse(host.trim())?.type ==
        InternetAddressType.IPv4;
  }

  Future<String?> _ipv4(String host) async {
    final trimmed = host.trim();
    if (InternetAddress.tryParse(trimmed)?.type == InternetAddressType.IPv4) {
      return trimmed;
    }
    final name = trimmed.toLowerCase().endsWith('.local')
        ? trimmed
        : '$trimmed.local';
    try {
      final addrs = await InternetAddress.lookup(
        name,
        type: InternetAddressType.IPv4,
      ).timeout(const Duration(seconds: 2));
      for (final a in addrs) {
        if (a.type == InternetAddressType.IPv4) return a.address;
      }
    } catch (_) {}
    return null;
  }

  void _failReady() {
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('closed'));
    }
  }

  Future<void> _write(List<int> packet) async {
    final socket = _socket;
    if (socket == null) return;
    socket.add(packet);
    await socket.flush();
  }

  Future<void> _releaseSocket() async {
    _ping?.cancel();
    _ping = null;
    _liveNotify?.cancel();
    _liveNotify = null;
    final sub = _sub;
    final socket = _socket;
    _sub = null;
    _socket = null;
    if (_session && socket != null) {
      try {
        socket.add(const [0xE0, 0x00]);
        await socket.flush().timeout(const Duration(milliseconds: 200));
      } catch (_) {}
    }
    _session = false;
    lastFreshPublishAt = null;
    _subscriptions.clear();
    _rx.clear();
    _boundHost = '';
    await sub?.cancel();
    try {
      await socket?.close();
    } catch (_) {}
  }

  Future<void> close() async {
    _gen++;
    _clearConnectInflight();
    _failReady();
    await _releaseSocket();
    live = null;
  }
}
