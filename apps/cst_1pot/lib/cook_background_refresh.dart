import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'app_setup_store.dart';
import 'controller_registry.dart';
import 'esphome_link.dart';

const kCookBackgroundRefreshTick = 'cst1pot_background_refresh_tick';

/// Keeps controller status fresh while the app is in the background (about every
/// 30 s). Android uses a data-sync foreground service; iOS uses BG fetch plus
/// in-process timers while the OS keeps the app alive.
class CookBackgroundRefresh extends ChangeNotifier {
  CookBackgroundRefresh._();

  static final instance = CookBackgroundRefresh._();

  static const _serviceId = 61024;

  var _initialized = false;
  var _enabled = true;
  var _serviceRunning = false;
  var _appBackgrounded = false;
  EsphomeLink? _link;

  bool get enabled => _enabled;

  Future<void> init({required EsphomeLink link}) async {
    _link = link;
    _enabled = await AppSetupStore.loadBackgroundRefreshEnabled();
    notifyListeners();
    if (_initialized) return;
    _initialized = true;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onTaskData);
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'cst1pot_cook_refresh',
        channelName: 'Controller status',
        channelDescription:
            'Refreshes cook status about every 30 seconds while the app is in the background.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(30000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  Future<void> setEnabled(bool on) async {
    _enabled = on;
    await AppSetupStore.saveBackgroundRefreshEnabled(on);
    notifyListeners();
    if (!on) {
      _link?.setAppBackgroundRefreshActive(false);
      await _stopService();
      if (_appBackgrounded) {
        ControllerRegistry.instance.stopLanReachabilityPolling();
      }
      return;
    }
    if (_appBackgrounded) {
      await _applyBackgroundState();
    }
  }

  Future<void> onAppLifecycle({
    required bool backgrounded,
    required bool demoRunning,
  }) async {
    _appBackgrounded = backgrounded;
    if (demoRunning || !_enabled) {
      _link?.setAppBackgroundRefreshActive(false);
      await _stopService();
      if (backgrounded) {
        ControllerRegistry.instance.stopLanReachabilityPolling();
      }
      return;
    }
    if (backgrounded) {
      await _applyBackgroundState();
      return;
    }
    _link?.setAppBackgroundRefreshActive(false);
    await _stopService();
    ControllerRegistry.instance.startLanReachabilityPolling();
  }

  Future<void> shutdown() async {
    FlutterForegroundTask.removeTaskDataCallback(_onTaskData);
    await _stopService();
  }

  Future<void> _applyBackgroundState() async {
    final link = _link;
    if (link == null || !_enabled) return;
    link.setAppBackgroundRefreshActive(true);
    ControllerRegistry.instance.startLanReachabilityPolling(
      interval: const Duration(seconds: 30),
    );
    await _ensurePermissions();
    await _startService();
    await link.runBackgroundRefreshTick();
  }

  Future<void> _ensurePermissions() async {
    if (!Platform.isAndroid) return;
    final perm = await FlutterForegroundTask.checkNotificationPermission();
    if (perm != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
  }

  Future<void> _startService() async {
    if (await FlutterForegroundTask.isRunningService) {
      _serviceRunning = true;
      return;
    }
    final result = await FlutterForegroundTask.startService(
      serviceId: _serviceId,
      notificationTitle: 'Chain Smoker',
      notificationText: 'Refreshing controller status every 30 s',
      callback: _cookBackgroundRefreshTaskEntry,
    );
    _serviceRunning = result is ServiceRequestSuccess;
  }

  Future<void> _stopService() async {
    if (!_serviceRunning && !await FlutterForegroundTask.isRunningService) {
      return;
    }
    await FlutterForegroundTask.stopService();
    _serviceRunning = false;
  }

  void _onTaskData(Object data) {
    if (data != kCookBackgroundRefreshTick) return;
    final link = _link;
    if (link == null || !_enabled || !_appBackgrounded) return;
    unawaited(link.runBackgroundRefreshTick());
  }
}

@pragma('vm:entry-point')
void _cookBackgroundRefreshTaskEntry() {
  FlutterForegroundTask.setTaskHandler(_CookBackgroundRefreshTaskHandler());
}

class _CookBackgroundRefreshTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    FlutterForegroundTask.sendDataToMain(kCookBackgroundRefreshTick);
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain(kCookBackgroundRefreshTick);
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
