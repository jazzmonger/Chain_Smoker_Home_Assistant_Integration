import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'about_diagnostics.dart';
import 'controller_registry.dart';
import 'cook_alert.dart';
import 'notification_choices.dart';
import 'push_notify.dart';
import 'lan_host.dart';
import 'models/device_state.dart';

/// Local notification for a cook-link alert. The same id is shown once.
class PhoneAlerts {
  PhoneAlerts._();

  static final instance = PhoneAlerts._();

  static const _iosAlerts = MethodChannel('com.chainsmoker.cst1pot/alerts');

  static String _smokerName() {
    final name = ControllerRegistry.instance.activeProfile?.displayName?.trim() ?? '';
    if (name.isNotEmpty) return name;
    return 'controller';
  }

  /// Friendly name plus the radio MAC suffix. Several controllers can notify.
  static String originLabel(DeviceState s) {
    final name = AboutDiagnostics.controllerDisplayName(
      s,
      profileName: ControllerRegistry.instance.activeProfile?.displayName,
    );
    final id = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    final mac = LanHost.grillMacSuffix6(id);
    if (name != '--' && mac != null && mac.isNotEmpty) return '$name $mac';
    if (name != '--') return name;
    if (mac != null && mac.isNotEmpty) return mac;
    return id.isEmpty ? 'Controller' : id;
  }

  static const _seenKey = 'cst_shown_alert_ids';

  FlutterLocalNotificationsPlugin? _plugin;
  final Set<String> _seen = {};
  final Set<String> _inFlight = {};

  /// True when iOS will not present a banner or lock-screen alert.
  final ValueNotifier<bool> systemDenied = ValueNotifier(false);
  var _ready = false;

  static const _androidChannel = AndroidNotificationDetails(
    'cst_cook_alert',
    'Cook alerts',
    channelDescription: 'Recipe messages and fire-out from the controller.',
    importance: Importance.high,
    priority: Priority.high,
  );

  static const _iosDetails = DarwinNotificationDetails(
    presentAlert: true,
    presentBanner: true,
    presentList: true,
    presentSound: true,
  );

  Future<void> init() async {
    if (_ready || kIsWeb) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: true,
        requestSoundPermission: true,
        requestBadgePermission: false,
      ),
    );
    final plugin = FlutterLocalNotificationsPlugin();
    _plugin = plugin;
    await plugin.initialize(settings: settings);
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, sound: true, badge: false);
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      await plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    }
    _ready = true;
    await _loadSeen();
    for (final id in await PushNotify.instance.shownIds()) {
      await dropUnshown(id);
    }
    // Drop any banner the phone guessed from a countdown. The controller
    // raises the real one when the Notify step starts.
    await _cancelAllPending();
  }

  /// Controller raised this event (cst/alert, live, or BLE). Drops a leftover
  /// pending banner with the same id. Does not count as shown: [show] posts it.
  void ingestControllerEvent(String eventId) {
    final id = eventId.trim();
    if (id.isEmpty) return;
    final nid = id.hashCode & 0x7fffffff;
    unawaited(_cancelPending(nid, id));
  }

  bool _claimOnce(String eventId) {
    final id = eventId.trim();
    if (id.isEmpty) return false;
    if (_seen.contains(id) || _inFlight.contains(id)) return false;
    _inFlight.add(id);
    _seen.add(id);
    unawaited(_saveSeen());
    unawaited(PushNotify.instance.remember(id));
    return true;
  }

  /// Remember [eventId] without posting. A finished recipe must not banner
  /// again the next time the app opens.
  Future<void> dropUnshown(String eventId) async {
    final id = eventId.trim();
    if (id.isEmpty) return;
    if (!_seen.contains(id)) {
      _seen.add(id);
      unawaited(_saveSeen());
    }
    final nid = id.hashCode & 0x7fffffff;
    await _cancelPending(nid, id);
  }

  Future<void> _loadSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _seen.addAll(prefs.getStringList(_seenKey) ?? const []);
    } catch (_) {}
  }

  Future<void> _saveSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = _seen.toList();
      final keep = ids.length <= 40 ? ids : ids.sublist(ids.length - 40);
      await prefs.setStringList(_seenKey, keep);
    } catch (_) {}
  }

  void _unclaim(String eventId) {
    _inFlight.remove(eventId.trim());
    _seen.remove(eventId.trim());
  }

  /// Drops every pending banner the phone handed to the system.
  /// A Notify step is posted only when the controller raises it.
  Future<void> cancelScheduled() async {
    await _cancelAllPending();
  }

  Future<bool> _post({
    required int nid,
    required String eventId,
    required String title,
    required String body,
  }) async {
    try {
      if (!kIsWeb && Platform.isIOS) {
        final status = await _iosAlerts.invokeMethod<String>('show', {
          'id': nid,
          'event': eventId,
          'title': title,
          'body': body,
          'seconds': 1,
        });
        systemDenied.value = status == 'denied';
        return status == 'ok' || status == null;
      }
      await _plugin?.show(
        id: nid,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _androidChannel.channelId,
            _androidChannel.channelName,
            channelDescription: _androidChannel.channelDescription,
            importance: Importance.high,
            priority: Priority.high,
            tag: eventId,
          ),
          iOS: _iosDetails,
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _cancelPending(int id, [String? eventId]) async {
    if (!kIsWeb && Platform.isIOS) {
      try {
        await _iosAlerts.invokeMethod<void>('cancel', {
          'id': id,
          if (eventId != null) 'event': eventId,
        });
      } catch (_) {}
      return;
    }
    await _plugin?.cancel(id: id);
  }

  Future<void> _cancelAllPending() async {
    if (kIsWeb) return;
    if (Platform.isIOS) {
      try {
        await _iosAlerts.invokeMethod<void>('cancelAll');
      } catch (_) {}
      return;
    }
    await _plugin?.cancelAll();
  }

  /// Posts this alert once. [again] is accepted from the background transition
  /// and does not post a second banner. A later wake must not repeat it.
  Future<void> show(CookAlert alert, {bool again = false}) async {
    if (kIsWeb) return;
    if (!NotificationChoices.instance.allows(alert.kind)) return;
    if (again && _seen.contains(alert.id.trim())) return;
    if (!_claimOnce(alert.id)) return;
    if (!_ready) {
      try {
        await init();
      } catch (_) {
        if (!again) _unclaim(alert.id);
        return;
      }
    }
    final id = alert.id.hashCode & 0x7fffffff;
    final title = alert.source.isEmpty ? 'Chain Smoker' : alert.source;
    await _cancelPending(id);
    final posted = await _post(
      nid: id,
      eventId: alert.id,
      title: title,
      body: alert.message.replaceAll('{smokername}', _smokerName()),
    );
    _inFlight.remove(alert.id);
    if (!posted && !again) {
      _unclaim(alert.id);
    }
  }
}
