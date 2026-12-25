import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'controller_registry.dart';
import 'notification_choices.dart';
import 'temps_series_look.dart';
import 'portal_api.dart';

/// Registers this handset for the portal backup and reports alerts it already showed.
class PushNotify {
  PushNotify._();

  static final instance = PushNotify._();

  static const _phoneKey = 'cst1pot_phone_key';
  int _lastOpenedN = 0;

  /// A tap on a banner. [onOpen] gets the title and the full body.
  void listen(void Function(String title, String body) onOpen) {
    Future<void> onCall(MethodCall call) async {
      if (call.method == 'opened') _emitOpened(call.arguments, onOpen);
    }

    _ios.setMethodCallHandler(onCall);
    _android.setMethodCallHandler(onCall);
    unawaited(_takeOpened(_ios, onOpen));
    unawaited(_takeOpened(_android, onOpen));
  }

  Future<void> _takeOpened(
    MethodChannel channel,
    void Function(String title, String body) onOpen,
  ) async {
    try {
      final raw = await channel.invokeMethod<dynamic>('takeOpened');
      _emitOpened(raw, onOpen);
    } catch (_) {}
  }

  void _emitOpened(Object? raw, void Function(String title, String body) onOpen) {
    if (raw is! Map) return;
    final n = int.tryParse('${raw['n'] ?? ''}') ?? 0;
    if (n != 0 && n == _lastOpenedN) return;
    if (n != 0) _lastOpenedN = n;
    final title = '${raw['title'] ?? ''}'.trim();
    final body = '${raw['body'] ?? ''}'.trim();
    if (title.isEmpty && body.isEmpty) return;
    onOpen(title, body);
  }

  static const _ios = MethodChannel('com.chainsmoker.cst1pot/alerts');
  static const _android = MethodChannel('com.chainsmoker.cst1pot/push');

  Future<String> phoneKey() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_phoneKey)?.trim() ?? '';
    if (saved.length >= 4) return saved;
    final next = List.generate(8, (_) => _hex[Random.secure().nextInt(16)]).join();
    await prefs.setString(_phoneKey, next);
    return next;
  }

  static const _hex = '0123456789abcdef';

  /// Ids the system already displayed. The app must not post them again.
  Future<List<String>> shownIds() async {
    if (kIsWeb) return const [];
    try {
      if (Platform.isIOS) {
        final raw = await _ios.invokeMethod<List<dynamic>>('shownIds');
        return [for (final id in raw ?? const []) id.toString()];
      }
      if (Platform.isAndroid) {
        final id = await _android.invokeMethod<String>('shownId');
        if (id == null || id.trim().isEmpty) return const [];
        return [id.trim()];
      }
    } catch (_) {}
    return const [];
  }

  Future<void> remember(String eventId) async {
    final id = eventId.trim();
    if (id.isEmpty || kIsWeb || !Platform.isIOS) return;
    try {
      await _ios.invokeMethod<void>('remember', {'id': id});
    } catch (_) {}
  }

  Future<void> register() async {
    if (kIsWeb) return;
    final choices = NotificationChoices.instance;
    final key = await phoneKey();
    String? token;
    String? platform;
    try {
      if (Platform.isIOS) {
        token = await _ios.invokeMethod<String>('token');
        platform = 'apns';
      } else if (Platform.isAndroid) {
        token = await _android.invokeMethod<String>('fcmToken');
        platform = 'fcm';
      }
    } catch (_) {
      return;
    }
    final trimmed = token?.trim() ?? '';
    if (platform == null || trimmed.length < 8) return;
    await ControllerRegistry.instance.ensureLoaded();
    final localOnly = ControllerRegistry.instance.localNotifyOnlyDeviceIds();
    try {
      await PortalApi().registerPushPhone({
        'phone_key': key,
        'platform': platform,
        'token': trimmed,
        'allowed': choices.allowed,
        'recipe': choices.recipe,
        'fire_out': choices.fireOut,
        'temperature': choices.temperature,
        'pellet': choices.pellet,
        'local_only_devices': localOnly,
      });
    } catch (_) {}
  }

  Future<void> syncSwitches() => register();

  Future<void> reportShown({
    required String deviceId,
    required String eventId,
  }) async {
    final id = eventId.trim();
    final device = deviceId.trim();
    if (id.isEmpty || device.isEmpty || kIsWeb) return;
    await remember(id);
    try {
      await PortalApi().reportAlertSeen({
        'device_id': device,
        'id': id,
        'phone_key': await phoneKey(),
      });
    } catch (_) {}
  }

  Future<void> reportCloudShown({
    required String deviceId,
    required String eventId,
    required String series,
    required double targetF,
  }) async {
    final device = deviceId.trim();
    if (device.isEmpty || kIsWeb) return;
    await remember(eventId);
    try {
      await PortalApi().reportAlertSeen({
        'device_id': device,
        'id': eventId,
        'phone_key': await phoneKey(),
        'series': series,
        'target_f': targetF,
      });
    } catch (_) {}
  }

  Future<void> syncCloudAlerts(
    String deviceId,
    Map<String, TempsSeriesAlert> alerts,
  ) async {
    final device = deviceId.trim();
    if (device.isEmpty || kIsWeb) return;
    final rows = <Map<String, Object>>[];
    for (final entry in alerts.entries) {
      if (!entry.key.startsWith('cloud:')) continue;
      rows.add({
        'series': entry.key,
        'target_f': entry.value.fahrenheit,
        'on': entry.value.on,
      });
    }
    try {
      await PortalApi().saveCloudAlerts({
        'device_id': device,
        'alerts': rows,
      });
    } catch (_) {}
  }
}
