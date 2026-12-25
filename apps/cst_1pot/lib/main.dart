import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'cook_background_refresh.dart';
import 'automation_semantics.dart';
import 'app_setup_store.dart';
import 'app_version.dart';
import 'active_controller_scope.dart';
import 'controller_lan_probe.dart';
import 'controller_registry.dart';
import 'controller_catalog.dart';
import 'demo/demo_cook.dart';
import 'devlog_uploader.dart';
import 'esphome_link.dart';
import 'notification_choices.dart';
import 'phone_alerts.dart';
import 'phone_tunnel.dart';
import 'push_notify.dart';
import 'home_assistant_link.dart';
import 'lan_host.dart';
import 'ble/cs1pot_ble_constants.dart';
import 'onboarding_step.dart';
import 'portal_api.dart';
import 'wifi_smoker_discovery.dart';
import 'widgets/onboarding/chain_smoker_logo.dart';
import 'app_color_theme.dart';
import 'phone_app_theme.dart';
import 'ipad_screen_scale.dart';
import 'phone_text_scale.dart';
import 'screens/ble_setup_screen.dart';
import 'screens/shell_screen.dart';

const _scaffoldBg = Color(0xFF080A0C);

/// Android only. Status and navigation bars stay hidden until a swipe from the edge.
Future<void> _androidFullScreen() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppVersion.load();
  try {
    await NotificationChoices.instance.load();
  } catch (_) {}
  try {
    await PhoneAlerts.instance.init();
  } catch (_) {}
  unawaited(PushNotify.instance.register());
  await _androidFullScreen();
  await AppSetupStore.forgetWifiLeftByFactoryReset();
  await AppSetupStore.runPortalAccountResetOnce();
  // Must run before any other FlutterBluePlus call: FBP creates its
  // CBCentralManager on the first platform call and reads showPowerAlert then.
  // false = no iOS "Turn On Bluetooth to Allow..." system alert; the app just
  // falls back to MQTT/VPN when Bluetooth is off.
  try {
    await FlutterBluePlus.setOptions(showPowerAlert: false);
  } catch (_) {}
  unawaited(DevlogUploader.instance.start());
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: _scaffoldBg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Text(
              details.exceptionAsString(),
              style: const TextStyle(color: Color(0xFFF4F4F5), fontSize: 13),
            ),
          ),
        ),
      ),
    );
  };
  runApp(const Cst1PotApp());
}

enum _AppPhase { booting, connecting, ready, connectFailed, bleSetup }

class Cst1PotApp extends StatefulWidget {
  const Cst1PotApp({super.key});

  @override
  State<Cst1PotApp> createState() => _Cst1PotAppState();
}

class _Cst1PotAppState extends State<Cst1PotApp> with WidgetsBindingObserver {
  final _navKey = GlobalKey<NavigatorState>();
  final EsphomeLink _link = EsphomeLink();
  final HomeAssistantLink _homeAssistant = HomeAssistantLink();
  final DemoCook _demo = DemoCook();
  _AppPhase _phase = _AppPhase.booting;
  String? _configuredHost;
  int _connectGen = 0;
  int _shellTab = 0;
  Timer? _lanConnectDialogTimer;
  bool _bleAutoScan = true;
  bool _grillResetDialogOpen = false;
  String? _openTitle;
  String? _openBody;

  @override
  void initState() {
    super.initState();
    PushNotify.instance.listen(_onNotificationOpened);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initApp());
    });
  }

  Future<void> _initApp() async {
    try {
      await CookBackgroundRefresh.instance.init(link: _link);
      await PhoneAppTheme.instance.load();
      await PhoneFontSize.instance.load();
      await AppSetupStore.migrateLegacyHomeAssistantPrefs();
      await AppSetupStore.migrateLegacyLanHost();
      await AppSetupStore.purgeUntrustedLanHost();
      await ControllerRegistry.instance.ensureLoaded();
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    } catch (e, st) {
      debugPrint('CST1Pot init: $e\n$st');
    }
    _link.resetGrillDisplayForLaunch();
    if (!mounted) return;
    _link.onGrillTrustMismatch = () {
      unawaited(_handleGrillTrustMismatch());
    };
    _link.onGrillRequiresBleSetup = () {
      unawaited(_forceBleSetupAfterGrillReset());
    };
    _link.onGrillFactoryResetFromPanel = () {
      unawaited(_forgetPhoneAfterPanelFactoryReset());
    };
    _link.onConfiguredHostChanged = (host) {
      if (!mounted) return;
      setState(() => _configuredHost = host);
    };
    _link.state.addListener(_onLinkStateChanged);
    _demo.addListener(_onLinkStateChanged);
    _demo.addListener(_onDemoModeChanged);
    unawaited(_homeAssistant.refreshFromStore());
    // Bring the in-app tailnet node up at launch, alongside BLE/LAN attempts.
    _link.warmPhoneTunnel();
    await _boot();
    _presentOpenedMessage();
  }

  void _onLinkStateChanged() {
    _scheduleInitializeSmokerDialog();
    _tryEnterControlShell();
    if (mounted && _phase == _AppPhase.connecting) {
      setState(() {});
    }
  }

  /// Control tab + graph after a local cook path is live, or after the VPS
  /// session is up when Wi-Fi and Bluetooth are not carrying the cook.
  bool _controlUiReady() {
    if (_demo.running) return true;
    if (_link.dataPathLive) return true;
    return _link.state.value.cloudViewLive;
  }

  void _beginStartupConnect(String host) {
    setState(() {
      _configuredHost = host;
      _shellTab = 0;
      _phase = _AppPhase.connecting;
    });
    _scheduleInitializeSmokerDialog();
  }

  void _tryEnterControlShell() {
    if (!mounted || _phase != _AppPhase.connecting) return;
    if (!_controlUiReady()) return;
    setState(() => _phase = _AppPhase.ready);
    _scheduleInitializeSmokerDialog();
  }

  void _onDemoModeChanged() {
    if (!mounted) return;
    _link.setDemoPaused(_demo.running);
    if (_demo.running) return;
    if (_phase != _AppPhase.ready) return;
    unawaited(_resumeLinkAfterDemo());
  }

  Future<void> _resumeLinkAfterDemo() async {
    if (_demo.running || !mounted || _phase != _AppPhase.ready) return;
    final host = await _link.restoreConfiguredHost();
    if (host == null || host.trim().isEmpty) return;
    await AppSetupStore.clearDemoWithoutGrill();
    if (!mounted || _demo.running) return;
    final normalized = LanHost.normalizeDisplay(host) ?? host.trim();
    setState(() => _configuredHost = normalized);
    _link.startBackgroundReconnect();
    unawaited(PhoneTunnel.logEnrollSnapshot(reason: 'demo off'));
    unawaited(_connectToConfiguredHost(normalized, background: true));
  }

  void _scheduleInitializeSmokerDialog() {
    _lanConnectDialogTimer?.cancel();
    _lanConnectDialogTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final open = state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _link.setAppForeground(open);
    final backgrounded = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    unawaited(
      CookBackgroundRefresh.instance.onAppLifecycle(
        backgrounded: backgrounded,
        demoRunning: _demo.running,
      ),
    );
    if (backgrounded) return;
    if (!open) return;
    if (_demo.running) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(PushNotify.instance.register());
      unawaited(_androidFullScreen());
      // Reuses the node if still Running; native redials bridges.
      _link.warmPhoneTunnel();
      unawaited(_link.reconcileGrillTrustIfBleConnected());
      unawaited(
        ControllerCatalog.syncPortalIfDue(
          lanCookLive: _link.lanCookPathLive,
          useBleForLocal: _link.commandPath.value.useBleForLocal,
          bleCookLive: _link.bleLinkUp,
        ),
      );
      unawaited(ControllerRegistry.instance.warmAllControllerLanIps());
      ControllerRegistry.instance.startLanReachabilityPolling();
      unawaited(_link.ensureHomeControllerLive());
    }
    _link.startBackgroundReconnect();
    unawaited(_link.ensureConnected());
    unawaited(_homeAssistant.refreshFromStore());
    _scheduleInitializeSmokerDialog();
  }

  void _enterDemoShell() {
    _demo.start(setpointF: 225);
    _demo.powerOff();
    _link.setDemoPaused(true);
    setState(() {
      _configuredHost = null;
      _shellTab = 0;
      _phase = _AppPhase.ready;
    });
  }

  Future<void> _skipToDemoMode() async {
    _connectGen++;
    _link.cancelConnectRetry();
    await AppSetupStore.markDemoWithoutGrill();
    if (!mounted) return;
    _enterDemoShell();
  }

  /// Leave Find and open the main screen. Address entry stays in Settings.
  Future<void> _skipToManualShell() async {
    _connectGen++;
    _link.cancelConnectRetry();
    _link.stopBackgroundReconnect();
    _demo.stop();
    _link.setDemoPaused(false);
    await AppSetupStore.clearDemoWithoutGrill();
    if (!mounted) return;
    setState(() {
      _shellTab = 0;
      _phase = _AppPhase.ready;
    });
  }

  /// Close the find screen. A saved controller comes back; otherwise the main screen opens.
  Future<void> _exitBleFind() async {
    await ControllerRegistry.instance.ensureLoaded();
    if (!mounted) return;
    if (_demo.running) {
      setState(() => _phase = _AppPhase.ready);
      return;
    }
    final host = await AppSetupStore.loadTrustedHost();
    final active = ControllerRegistry.instance.activeDeviceId ?? '';
    final saved = host != null && host.trim().isNotEmpty;
    if (!mounted) return;
    if (!saved && active.isEmpty) {
      await _skipToManualShell();
      return;
    }
    final normalized = saved ? (LanHost.normalizeDisplay(host) ?? host.trim()) : null;
    _connectGen++;
    _link.cancelConnectRetry();
    setState(() {
      if (normalized != null) _configuredHost = normalized;
      _shellTab = 0;
      _phase = _AppPhase.ready;
    });
    _link.startBackgroundReconnect();
    if (normalized != null) {
      unawaited(_connectToConfiguredHost(normalized, background: true));
    }
  }

  Future<void> _boot() async {
    try {
      await _link.restoreConfiguredHost();
      await ControllerRegistry.instance.ensureLoaded();
      final active = ControllerRegistry.instance.activeDeviceId;
      if (active != null && active.isNotEmpty) {
        await ControllerRegistry.instance.loadActiveFromSlot(active);
        await _link.applyActiveControllerFromPrefs();
      }
      final done = await AppSetupStore.isSetupDone();
      final saved = await AppSetupStore.loadTrustedHost();
      if (!mounted) return;
      if (done && saved != null && saved.trim().isNotEmpty) {
        final activeId = ControllerRegistry.instance.activeDeviceId ?? '';
        final profileLan =
            ControllerRegistry.instance.activeProfile?.lanHost ?? '';
        final splitRadio = activeId.isNotEmpty &&
            LanHost.isSplitRadioId(activeId);
        if (LanHost.isSplitRadioId(saved) ||
            splitRadio ||
            Cs1PotBle.isSplitHost(profileLan)) {
          final paired = ControllerRegistry.instance.profiles
              .any((p) => p.phoneCanUseLocally());
          if (!paired) {
            _goBleSetup(autoScan: true);
            return;
          }
          if (LanHost.isSplitUnitHost(saved) || Cs1PotBle.isSplitHost(saved)) {
            await _openSplitHome(saved);
          } else {
            await _openSplitHomeWithPortalHost(saved);
          }
          return;
        }
        await AppSetupStore.clearDemoWithoutGrill();
        await AppSetupStore.clearMandatoryBleSetup();
        final host = LanHost.normalizeDisplay(saved) ?? saved.trim();
        _link.clearLiveTempsUntilValid();
        _link.showWifiConnecting();
        _beginStartupConnect(host);
        _link.startBackgroundReconnect();
        unawaited(_link.ensureHomeControllerLive());
        unawaited(PhoneTunnel.logEnrollSnapshot(reason: 'app boot'));
        unawaited(
          _connectToConfiguredHost(
            host,
            background: true,
            verifyProvisionBeforeReady: true,
          ),
        );
        unawaited(ControllerRegistry.instance.warmAllControllerLanIps());
        ControllerRegistry.instance.startLanReachabilityPolling();
        return;
      }
      if (await AppSetupStore.loadMandatoryBleSetup()) {
        _demo.stop();
        _link.setDemoPaused(false);
        await AppSetupStore.clearDemoWithoutGrill();
        if (!mounted) return;
        await ControllerRegistry.instance.ensureLoaded();
        final forgotten = ControllerRegistry.instance.activeDeviceId;
        if (forgotten != null && forgotten.isNotEmpty) {
          await ControllerRegistry.instance.removeControllerFromPhone(forgotten);
        }
        ControllerCatalog.invalidatePortalCache();
        if (!mounted) return;
        _goBleSetup(autoScan: true);
        return;
      }
      if (await AppSetupStore.loadDemoWithoutGrill()) {
        if (ControllerRegistry.instance.profiles.isNotEmpty) {
          await AppSetupStore.clearDemoWithoutGrill();
        } else {
          if (!mounted) return;
          _enterDemoShell();
          return;
        }
      }
      if (ControllerRegistry.instance.profiles.isNotEmpty) {
        final pick = ControllerRegistry.instance.activeProfile ??
            ControllerRegistry.instance.profiles.first;
        await ControllerRegistry.instance.setActive(pick.deviceId);
        await ControllerRegistry.instance.loadActiveFromSlot(pick.deviceId);
        await _link.applyActiveControllerFromPrefs();
        await ControllerRegistry.instance.refreshLanIpForDevice(pick.deviceId);
        final profile = ControllerRegistry.instance.activeProfile ?? pick;
        final host = profile.lanHost?.trim();
        final ip = profile.discoveredLanIp ?? profile.manualLanIp;
        final hostLabel = (host != null && host.isNotEmpty)
            ? (LanHost.normalizeDisplay(host) ?? host)
            : LanHost.stripLocalSuffix(
                LanHost.normalizeDisplay(profile.deviceId) ?? profile.deviceId,
              );
        if (LanHost.isSplitRadioId(profile.deviceId) ||
            LanHost.isSplitRadioId(hostLabel) ||
            Cs1PotBle.isSplitHost(profile.lanHost)) {
          if (profile.phoneCanUseLocally()) {
            await _openSplitHome(hostLabel);
          } else {
            _goBleSetup(autoScan: true);
          }
          return;
        }
        if (ip != null && LanHost.isIpv4(ip.trim())) {
          if (host != null && host.isNotEmpty) {
            await AppSetupStore.markSetupDone(host: hostLabel);
          }
          if (!mounted) return;
          await _connectWifiSmoker(
            WifiSmoker(
              hostname: hostLabel,
              ip: ip.trim(),
              name: profile.label,
            ),
          );
          return;
        }
        if (host != null && host.isNotEmpty) {
          await AppSetupStore.markSetupDone(host: hostLabel);
          if (!mounted) return;
          _link.clearLiveTempsUntilValid();
          _beginStartupConnect(hostLabel);
          _link.startBackgroundReconnect();
          unawaited(
            _connectToConfiguredHost(
              hostLabel,
              background: true,
              verifyProvisionBeforeReady: false,
            ),
          );
          return;
        }
      }
      _goBleSetup(autoScan: true);
    } catch (e, st) {
      debugPrint('CST1Pot boot failed: $e\n$st');
      if (mounted) {
        _goBleSetup(autoScan: false);
      }
    }
  }

  Future<void> _connectToConfiguredHost(
    String host, {
    bool markSetupOnSuccess = false,
    bool afterProvision = false,
    bool background = false,
    bool verifyProvisionBeforeReady = false,
  }) async {
    if (!mounted || _demo.running) return;
    final gen = ++_connectGen;
    _link.clearLiveTempsUntilValid();
    if (!background) {
      setState(() {
        _configuredHost = host;
        _shellTab = 0;
        _phase = _AppPhase.connecting;
      });
      _scheduleInitializeSmokerDialog();
    } else {
      _configuredHost = host;
    }

    final ok = await _link.connectWithRetry(
      host: host,
      maxAttempts: afterProvision ? 15 : 6,
      delay: const Duration(seconds: 2),
      initialDelay: afterProvision ? const Duration(seconds: 4) : Duration.zero,
      freshLanResolve: afterProvision,
    );

    if (!mounted || gen != _connectGen) return;
    if (ok) {
      if (_demo.running) {
        _demo.stop();
        await AppSetupStore.clearDemoWithoutGrill();
      }
      if (verifyProvisionBeforeReady) {
        final needsBle = await _link.probeBleReprovisionFromLive();
        if (!mounted || gen != _connectGen) return;
        if (needsBle) {
          _goBleSetup(autoScan: true);
          return;
        }
      }
      if (afterProvision) {
        unawaited(_link.syncGrillTempUnitsFromPhone(retries: 8));
      }
      if (markSetupOnSuccess) {
        await AppSetupStore.markSetupDone(host: host);
        await AppSetupStore.saveOnboardingStep(OnboardingStep.done);
      }
      _link.startBackgroundReconnect();
      _tryEnterControlShell();
      _scheduleInitializeSmokerDialog();
      return;
    }
    if (!mounted || gen != _connectGen) return;
    if (_link.mqttNeedsBleRepair || _link.mqttAuthBackoffActive) {
      if (afterProvision) {
        setState(() => _phase = _AppPhase.connectFailed);
        _scheduleInitializeSmokerDialog();
      } else {
        _goBleSetup(autoScan: true);
      }
      return;
    }
    if (!mounted || gen != _connectGen) return;
    if (afterProvision) {
      _link.startBackgroundReconnect();
      setState(() {
        _phase = _AppPhase.connectFailed;
      });
      _scheduleInitializeSmokerDialog();
      return;
    }
    _link.startBackgroundReconnect();
    if (_controlUiReady()) {
      setState(() => _phase = _AppPhase.ready);
    } else {
      setState(() => _phase = _AppPhase.connecting);
    }
    _scheduleInitializeSmokerDialog();
  }

  void _cancelConnecting() {
    _connectGen++;
    _link.cancelConnectRetry();
    _link.stopBackgroundReconnect();
    _goBleSetup(autoScan: true);
  }

  void _openSettingsWhileConnecting() {
    _connectGen++;
    if (!mounted) return;
    setState(() {
      _shellTab = 3;
      _phase = _AppPhase.ready;
    });
  }

  /// Wi-Fi (Bonjour) scan tap: connect over the existing local MQTT path.
  ///
  /// [switchGen] is set by a controller switch. A newer switch stops this one
  /// before it saves anything for its controller.
  Future<void> _connectWifiSmoker(
    WifiSmoker controller, {
    int? switchGen,
  }) async {
    bool superseded() => switchGen != null && switchGen != _connectGen;
    _link.applyTwoCpuDiscovery(splitMcu: controller.splitMcu);
    final host = LanHost.normalizeDisplay(controller.hostname) ?? controller.ip;
    final grillId = LanHost.canonicalUnitHost(
          savedHost: host,
          grillLanHostname: host,
        ) ??
        LanHost.normalizeDeviceId(controller.hostname) ??
        host;
    if (grillId.isNotEmpty) {
      await ControllerRegistry.instance.setActive(grillId);
      await ControllerRegistry.instance.loadActiveFromSlot(grillId);
      await _link.applyActiveControllerFromPrefs();
    }
    var ip = controller.ip.trim();
    if (!controller.splitMcu && grillId.isNotEmpty) {
      final resolved =
          await ControllerRegistry.instance.resolveLanIpv4ForRelink(grillId);
      if (resolved != null && LanHost.isIpv4(resolved)) {
        ip = resolved;
      }
    }
    if (superseded()) return;
    await _link.connectManualIpv4(ip);
    if (!mounted || superseded()) return;
    await AppSetupStore.markSetupDone(host: host);
    await ControllerRegistry.instance.completeControllerProvision(
      deviceId: grillId,
      host: host,
    );
    await ControllerRegistry.instance.noteDiscoveredLanIp(
      grillId,
      ip,
    );
    if (!mounted) return;
    if (!controller.splitMcu) {
      await _link.ensureHomeControllerLive();
      if (!mounted) return;
      _link.startBackgroundReconnect();
    }
    setState(() {
      _configuredHost = host;
      _shellTab = 0;
      _phase = _AppPhase.connecting;
    });
    _tryEnterControlShell();
    _scheduleInitializeSmokerDialog();
  }

  /// Saved split controller. Open the app. Do not dial the old broker port.
  Future<void> _openSplitHome(String host) async {
    final display = LanHost.normalizeDisplay(host) ?? host.trim();
    await AppSetupStore.clearDemoWithoutGrill();
    await AppSetupStore.clearMandatoryBleSetup();
    if (!await AppSetupStore.isSetupDone() && display.isNotEmpty) {
      await AppSetupStore.markSetupDone(host: display);
    }
    _link.applyTwoCpuDiscovery(splitMcu: true);
    _link.clearLiveTempsUntilValid();
    _link.showWifiConnecting();
    _link.startBackgroundReconnect();
    unawaited(PhoneTunnel.logEnrollSnapshot(reason: 'app boot split'));
    unawaited(_link.ensureHomeControllerLive());
    unawaited(
      _connectToConfiguredHost(
        display,
        background: true,
        verifyProvisionBeforeReady: false,
      ),
    );
    unawaited(ControllerRegistry.instance.warmAllControllerLanIps());
    ControllerRegistry.instance.startLanReachabilityPolling();
    if (!mounted) return;
    _beginStartupConnect(display);
  }

  /// Split radio id in the registry but portal-style saved host name.
  Future<void> _openSplitHomeWithPortalHost(String savedHost) async {
    final display = LanHost.normalizeDisplay(savedHost) ?? savedHost.trim();
    await AppSetupStore.clearDemoWithoutGrill();
    await AppSetupStore.clearMandatoryBleSetup();
    await ControllerRegistry.instance.ensureLoaded();
    final profile = ControllerRegistry.instance.activeProfile;
    final radioLan = profile?.lanHost?.trim() ?? '';
    var dialHost = display;
    if (Cs1PotBle.isSplitHost(radioLan)) {
      dialHost = LanHost.normalizeDisplay(radioLan) ?? radioLan;
    } else {
      final activeId = ControllerRegistry.instance.activeDeviceId ?? '';
      if (LanHost.isSplitUnitHost(activeId)) {
        dialHost = LanHost.withLocalSuffix(activeId);
      }
    }
    _link.applyTwoCpuDiscovery(splitMcu: true);
    _link.clearLiveTempsUntilValid();
    _link.showWifiConnecting();
    _link.startBackgroundReconnect();
    unawaited(PhoneTunnel.logEnrollSnapshot(reason: 'app boot split'));
    unawaited(_link.ensureHomeControllerLive());
    unawaited(
      _connectToConfiguredHost(
        dialHost,
        background: true,
        verifyProvisionBeforeReady: true,
      ),
    );
    unawaited(ControllerRegistry.instance.warmAllControllerLanIps());
    ControllerRegistry.instance.startLanReachabilityPolling();
    if (!mounted) return;
    _beginStartupConnect(display);
  }

  void _goBleSetup({
    bool autoScan = true,
    BleSetupMode mode = BleSetupMode.initial,
  }) {
    if (!mounted) return;
    _connectGen++;
    _link.cancelConnectRetry();
    _link.stopBackgroundReconnect();
    setState(() {
      _bleSetupEpoch++;
      _bleAutoScan = autoScan;
      _bleSetupMode = mode;
      _phase = _AppPhase.bleSetup;
    });
  }

  int _bleSetupEpoch = 0;
  BleSetupMode _bleSetupMode = BleSetupMode.initial;

  Future<void> _retryConnect() async {
    _goBleSetup(autoScan: true);
  }

  Future<void> _switchActiveController(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    final gen = ++_connectGen;
    await ControllerRegistry.instance.persistActiveToSlot();
    await ControllerRegistry.instance.setActive(id);
    await ControllerRegistry.instance.loadActiveFromSlot(id);
    if (!mounted || gen != _connectGen) return;
    await _link.prepareSwitch();
    await _link.applyActiveControllerFromPrefs();
    _link.clearCookStateForControllerSwitch();
    unawaited(ControllerRegistry.instance.warmAllControllerLanIps());
    final profile = ControllerRegistry.instance.activeProfile;
    final split = ControllerLanProbe.profileIsSplitUnit(
      deviceId: id,
      lanHost: profile?.lanHost,
    );
    _link.applyTwoCpuDiscovery(splitMcu: split);
    final resolved = await ControllerRegistry.instance.resolveLanIpv4ForRelink(
      id,
      fastSwitch: true,
    );
    // The address lookup is slow for a controller that is off. A newer
    // selection made meanwhile owns the link and the saved settings.
    if (!mounted || gen != _connectGen) return;
    final ip = profile?.discoveredLanIp ?? profile?.manualLanIp;
    final useIp = resolved ??
        (ip != null && LanHost.isIpv4(ip.trim()) ? ip.trim() : null);
    if (useIp != null && LanHost.isIpv4(useIp)) {
      final hostLabel = LanHost.stripLocalSuffix(
        LanHost.normalizeDeviceId(id) ?? id,
      );
      await _connectWifiSmoker(
        WifiSmoker(
          hostname: hostLabel,
          ip: useIp,
          name: profile?.label ?? hostLabel,
          splitMcu: split,
        ),
        switchGen: gen,
      );
      if (!mounted || gen != _connectGen) return;
      setState(() => _phase = _AppPhase.ready);
      return;
    }
    final host = await AppSetupStore.loadTrustedHost();
    if (host != null && host.trim().isNotEmpty) {
      final normalized = LanHost.normalizeDisplay(host) ?? host.trim();
      setState(() => _configuredHost = normalized);
      final ok = await _link.connectAfterControllerSwitch(host: normalized);
      if (!mounted || gen != _connectGen) return;
      if (!ok) {
        _link.startBackgroundReconnect();
      } else {
        unawaited(_link.ensureHomeControllerLive());
      }
      setState(() => _phase = _AppPhase.ready);
      return;
    }
    _goBleSetup(autoScan: true, mode: BleSetupMode.addController);
  }

  void _goAddController() {
    _goBleSetup(autoScan: true, mode: BleSetupMode.addController);
  }

  Future<void> _pairPortalController(String deviceId) async {
    final id =
        LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim().toLowerCase();
    if (id.isEmpty) return;
    await ControllerRegistry.instance.ensureLoaded();
    final reg = ControllerRegistry.instance;
    final hasLocal = reg.profiles.any(
      (p) => LanHost.deviceIdsMatch(p.deviceId, id),
    );
    if (hasLocal) {
      await reg.setActive(id);
      await reg.loadActiveFromSlot(id);
      await _link.applyActiveControllerFromPrefs();
      await _pairAgain();
      return;
    }
    _goBleSetup(autoScan: true, mode: BleSetupMode.addController);
  }

  Future<void> _reconfigure() async {
    await ControllerRegistry.instance.persistActiveToSlot();
    final active = ControllerRegistry.instance.activeDeviceId;
    if (active != null && active.isNotEmpty) {
      await _removeController(active, portalUnlink: false);
      return;
    }
    await AppSetupStore.clearForReprovision();
    _demo.stop();
    _link.setDemoPaused(false);
    await _link.disconnect(clearState: true);
    _link.stopBackgroundReconnect();
    _goBleSetup();
  }

  void _showRemoveControllerSnack(String message) {
    final ctx = _navKey.currentContext;
    if (ctx == null || message.isEmpty) return;
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<bool> _removeController(
    String deviceId, {
    required bool portalUnlink,
  }) async {
    final id =
        LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim().toLowerCase();
    if (id.isEmpty) return false;

    String? portalWarning;
    if (portalUnlink) {
      try {
        await PortalApi().unlinkMyDevice(id);
        ControllerCatalog.invalidatePortalCache();
      } on PortalApiException catch (e) {
        portalWarning = e.message;
      } catch (_) {
        portalWarning = 'unlink failed';
      }
    }

    await ControllerRegistry.instance.ensureLoaded();
    final reg = ControllerRegistry.instance;
    final activeId = reg.activeDeviceId;
    final wasActive =
        activeId != null && LanHost.deviceIdsMatch(activeId, id);

    if (wasActive) {
      await reg.persistActiveToSlot();
      await _link.prepareSwitch();
      _demo.stop();
      _link.setDemoPaused(false);
      await _link.disconnect(clearState: true);
      _link.stopBackgroundReconnect();
    }

    final removed = await reg.removeControllerFromPhone(deviceId);
    ControllerCatalog.invalidatePortalCache();
    if (!portalUnlink) {
      // The account keeps the controller. This phone's list does not.
      await reg.hidePortalDeviceOnPhone(deviceId);
    }
    if (!removed) {
      // Unlink was requested and the account refused it, and this phone
      // had nothing saved for that controller.
      if (portalUnlink && portalWarning != null) return false;
      return true;
    }

    if (portalWarning != null) {
      _showRemoveControllerSnack(
        'Removed from this phone. Online portal: $portalWarning',
      );
    }

    if (!wasActive) return true;

    final next = reg.activeDeviceId;
    if (next != null &&
        next.isNotEmpty &&
        !LanHost.deviceIdsMatch(next, id)) {
      // Global settings still describe the controller just removed.
      // Load the next one before the switch saves that slot.
      await reg.loadActiveFromSlot(next);
      await _switchActiveController(next);
      return true;
    }

    await AppSetupStore.clearForReprovision();
    _demo.stop();
    _link.setDemoPaused(false);
    await _link.disconnect(clearState: true);
    _link.stopBackgroundReconnect();
    if (!mounted) return true;
    _navKey.currentState?.popUntil((route) => route.isFirst);
    _goBleSetup();
    return true;
  }

  Future<void> _finishBleSetup() async {
    final onboarding = await AppSetupStore.loadOnboardingStep();
    final lanIp = await AppSetupStore.loadLastLanIp() ??
        await AppSetupStore.loadLastLanIpForActiveDevice();
    final setupDone = await AppSetupStore.isSetupDone();
    final wifiDone = setupDone ||
        onboarding == OnboardingStep.verifyLan ||
        onboarding == OnboardingStep.done ||
        (lanIp != null && lanIp.trim().isNotEmpty);
    if (!wifiDone) {
      _goBleSetup(autoScan: false);
      return;
    }
    final host = await AppSetupStore.loadTrustedHost();
    if (host == null || host.trim().isEmpty) {
      _goBleSetup(autoScan: true);
      return;
    }
    final normalized = LanHost.normalizeDisplay(host) ?? host.trim();
    await ControllerRegistry.instance.ensureLoaded();
    final activeId = ControllerRegistry.instance.activeDeviceId ?? '';
    if (activeId.isNotEmpty) {
      await ControllerRegistry.instance.loadActiveFromSlot(activeId);
    }
    await _link.applyActiveControllerFromPrefs();
    final profileLan = ControllerRegistry.instance.activeProfile?.lanHost ?? '';
    final split = Cs1PotBle.isSplitHost(normalized) ||
        Cs1PotBle.isSplitHost(profileLan) ||
        LanHost.isSplitRadioId(normalized) ||
        LanHost.isSplitRadioId(activeId);
    if (split) {
      _link.applyTwoCpuDiscovery(splitMcu: true);
    }
    final ssid = await AppSetupStore.loadLastWifiSsid();
    if (ssid != null && ssid.isNotEmpty) {
      _link.noteProvisionedWifi(ssid);
    }
    if (!mounted) return;
    await AppSetupStore.saveOnboardingStep(OnboardingStep.verifyLan);
    _connectGen++;
    _link.cancelConnectRetry();
    _link.clearLiveTempsUntilValid();
    _link.showWifiConnecting();
    _link.startBackgroundReconnect();
    // Leave the paired splash now. The live wait used to keep this screen up
    // with no button while Wi-Fi and MQTT finished.
    _beginStartupConnect(normalized);
    unawaited(PhoneTunnel.logEnrollSnapshot(reason: 'after BLE provision'));
    await _link.ensureHomeControllerLive(extendedWait: true);
    unawaited(ControllerRegistry.instance.warmAllControllerLanIps());
    ControllerRegistry.instance.startLanReachabilityPolling();
    if (!mounted) return;
    unawaited(
      _connectToConfiguredHost(
        normalized,
        markSetupOnSuccess: true,
        afterProvision: true,
        background: true,
      ),
    );
  }

  Future<void> _forgetPhoneAfterPanelFactoryReset() async {
    if (!mounted || _phase == _AppPhase.bleSetup) return;
    await _link.clearPhoneSetupForReprovision();
    if (!mounted) return;
    await _enterMandatoryBleProvisionAfterFactoryReset();
  }

  Future<void> _enterMandatoryBleProvisionAfterFactoryReset() async {
    _connectGen++;
    _link.cancelConnectRetry();
    _link.stopBackgroundReconnect();
    _demo.stop();
    _link.setDemoPaused(false);
    await AppSetupStore.markMandatoryBleSetup();
    await _link.disconnect(clearState: true);
    if (!mounted) return;
    _navKey.currentState?.popUntil((route) => route.isFirst);
    _goBleSetup(autoScan: true);
  }

  Future<void> _pairAgain() async {
    _connectGen++;
    _link.cancelConnectRetry();
    _link.stopBackgroundReconnect();
    await _link.disconnect(clearState: false);
    if (!mounted) return;
    _navKey.currentState?.popUntil((route) => route.isFirst);
    _goBleSetup(autoScan: true);
  }

  Future<void> _forceBleSetupAfterGrillReset() async {
    if (!mounted || _phase == _AppPhase.bleSetup) return;
    _connectGen++;
    _link.cancelConnectRetry();
    _link.stopBackgroundReconnect();
    await _link.disconnect(clearState: false);
    if (!mounted) return;
    _navKey.currentState?.popUntil((route) => route.isFirst);
    _goBleSetup(autoScan: true);
  }

  void _onNotificationOpened(String title, String body) {
    _openTitle = title;
    _openBody = body;
    _presentOpenedMessage();
    if (_openBody != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _presentOpenedMessage());
    }
  }

  void _presentOpenedMessage() {
    final title = _openTitle;
    final body = _openBody;
    if (title == null || body == null || !mounted) return;
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    _openTitle = null;
    _openBody = null;
    final heading = title.trim().isEmpty ? 'Chain Smoker' : title.trim();
    final text = body.trim().isEmpty ? heading : body.trim();
    showDialog<void>(
      context: ctx,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          title: Text(
            heading,
            style: const TextStyle(color: Color(0xFFF4F4F5)),
          ),
          content: SingleChildScrollView(
            child: SelectableText(
              text,
              style: const TextStyle(color: Color(0xFFF4F4F5), fontSize: 16),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  void _onSmokerFactoryReset() {
    unawaited(_forceBleSetupAfterGrillReset());
  }

  Future<void> _handleGrillTrustMismatch() async {
    if (_grillResetDialogOpen || !mounted) return;
    if (_phase == _AppPhase.bleSetup) return;
    _grillResetDialogOpen = true;
    final ctx = _navKey.currentContext;
    if (ctx == null) {
      _grillResetDialogOpen = false;
      return;
    }
    final rePair = await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1C1C1E),
          title: const Text(
            'Controller was reset',
            style: TextStyle(color: Color(0xFFF4F4F5)),
          ),
          content: const Text(
            'This controller is no longer paired with your phone. Re-pair over Bluetooth to restore Wi-Fi and remote access.',
            style: TextStyle(color: Color(0xFFA1A1AA)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Not now'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Re-pair'),
            ),
          ],
        );
      },
    );
    _grillResetDialogOpen = false;
    if (rePair == true && mounted) {
      await _reconfigure();
    }
  }

  @override
  void dispose() {
    _lanConnectDialogTimer?.cancel();
    unawaited(CookBackgroundRefresh.instance.shutdown());
    _link.state.removeListener(_onLinkStateChanged);
    _demo.removeListener(_onLinkStateChanged);
    _demo.removeListener(_onDemoModeChanged);
    _link.dispose();
    _homeAssistant.dispose();
    _demo.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  ThemeData _theme(AppColorTheme colors) {
    final scheme = colors.light ? const ColorScheme.light() : const ColorScheme.dark();
    return ThemeData(
      brightness: colors.light ? Brightness.light : Brightness.dark,
      scaffoldBackgroundColor: colors.bg,
      colorScheme: scheme.copyWith(
        primary: colors.primary,
        secondary: colors.live,
        surface: colors.surface,
        onSurface: colors.text,
      ),
      useMaterial3: true,
    );
  }

  @override
  Widget build(BuildContext context) {

    Widget home;
    switch (_phase) {
      case _AppPhase.booting:
        home = const Scaffold(
          backgroundColor: _scaffoldBg,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ChainSmokerLogo(height: 120, width: 220),
                SizedBox(height: 24),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Color(0xFF32ADE6),
                  ),
                ),
                SizedBox(height: 16),
                Text(
                  'Connecting',
                  style: TextStyle(
                    color: Color(0xFFF4F4F5),
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      case _AppPhase.connecting:
        home = _StartupConnectingScreen(
          host: _configuredHost ?? '',
          detail: _link.startupConnectDetail,
          onCancel: _cancelConnecting,
          onSettings: _openSettingsWhileConnecting,
          onBluetoothSetup: () => _goBleSetup(autoScan: true),
        );
      case _AppPhase.connectFailed:
        home = _StartupConnectFailedScreen(
          host: _configuredHost ?? '',
          linkLabel: _link.state.value.linkLabel,
          onRetry: _retryConnect,
          onReconfigure: () => _goBleSetup(autoScan: true),
        );
      case _AppPhase.bleSetup:
        home = BleSetupScreen(
          key: ValueKey(_bleSetupEpoch),
          allowSkip: _bleSetupMode == BleSetupMode.initial,
          autoScan: _bleAutoScan,
          mode: _bleSetupMode,
          onWifiSmoker: _connectWifiSmoker,
          onSkipToDemo: _skipToDemoMode,
          onSkipToManual: _skipToManualShell,
          onExit: _exitBleFind,
          onComplete: () {
            _navKey.currentState?.popUntil((route) => route.isFirst);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              unawaited(_finishBleSetup());
            });
          },
        );
      case _AppPhase.ready:
        home = ShellScreen(
          link: _link,
          homeAssistant: _homeAssistant,
          demo: _demo,
          initialTab: _shellTab,
          onReprovision: _onSmokerFactoryReset,
          onPairAgain: () => unawaited(_pairAgain()),
          onFactoryResetComplete: _enterMandatoryBleProvisionAfterFactoryReset,
          onConfigureWifi: () => _goBleSetup(autoScan: true),
          onReconfigure: _reconfigure,
          onSwitchController: _switchActiveController,
          onAddController: _goAddController,
          onPairController: _pairPortalController,
          onRemoveController: _removeController,
          onAutoReconnect: () async {
            if (_demo.running) return;
            final host = await _link.restoreConfiguredHost();
            if (host == null || host.trim().isEmpty) return;
            _link.clearLiveTempsUntilValid();
            _link.showWifiConnecting();
            _link.startBackgroundReconnect();
            unawaited(PhoneTunnel.logEnrollSnapshot(reason: 'shell resume'));
            await _link.connectWithRetry(
              host: host.trim(),
              maxAttempts: 6,
              delay: const Duration(seconds: 2),
            );
          },
        );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        PhoneAppTheme.instance,
        PhoneFontSize.instance,
      ]),
      builder: (context, _) {
        return ActiveControllerScope(
          registry: ControllerRegistry.instance,
          child: MaterialApp(
            navigatorKey: _navKey,
            title: 'Chain Smoker',
            debugShowCheckedModeBanner: false,
            theme: _theme(PhoneAppTheme.instance.colors),
            builder: (context, child) {
              return MediaQuery(
                data: PhoneTextScale.apply(MediaQuery.of(context)),
                child: IpadScreenScale(
                  child: child ?? const SizedBox.shrink(),
                ),
              );
            },
            home: home,
          ),
        );
      },
    );
  }
}

class _StartupConnectingScreen extends StatelessWidget {
  const _StartupConnectingScreen({
    required this.host,
    required this.detail,
    required this.onCancel,
    required this.onSettings,
    required this.onBluetoothSetup,
  });

  final String host;
  final String detail;
  final VoidCallback onCancel;
  final VoidCallback onSettings;
  final VoidCallback onBluetoothSetup;

  @override
  Widget build(BuildContext context) {
    const btnStyle = TextStyle(
      color: Color(0xFF3B82F6),
      fontSize: 17,
      fontWeight: FontWeight.w400,
    );
    return Semantics(
      container: true,
      label: AutomationSemantics.connecting,
      child: Scaffold(
        backgroundColor: _scaffoldBg,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: onCancel,
                      child: const Text('Cancel', style: btnStyle),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: onSettings,
                      child: const Text('Settings', style: btnStyle),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: ChainSmokerLogo(height: 150, width: 280)),
                      const SizedBox(height: 20),
                      const Center(
                        child: SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Color(0xFF32ADE6),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Connecting',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFFF4F4F5),
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _OneLineHost(
                        host.isEmpty ? 'Looking up saved hostname...' : host,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        detail,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF71717A),
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 20),
                      TextButton(
                        onPressed: onBluetoothSetup,
                        child: const Text(
                          'Search again',
                          style: TextStyle(
                            color: Color(0xFF22D3EE),
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OneLineHost extends StatelessWidget {
  const _OneLineHost(this.host, {this.color = const Color(0xFF9CA3AF)});

  final String host;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        host,
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.center,
        style: TextStyle(color: color, fontSize: 13, letterSpacing: -0.2),
      ),
    );
  }
}

class _StartupConnectFailedScreen extends StatelessWidget {
  const _StartupConnectFailedScreen({
    required this.host,
    required this.linkLabel,
    required this.onRetry,
    required this.onReconfigure,
  });

  final String host;
  final String linkLabel;
  final VoidCallback onRetry;
  final VoidCallback onReconfigure;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _scaffoldBg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              const Icon(Icons.wifi_off, size: 56, color: Color(0xFF9CA3AF)),
              const SizedBox(height: 20),
              const Text(
                'Could not reach the controller',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFF4F4F5),
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              _OneLineHost(
                host.isEmpty ? 'No hostname saved.' : host,
                color: const Color(0xFF22D3EE),
              ),
              const SizedBox(height: 12),
              const Text(
                'Check that the controller is powered on, on your Wi-Fi, and that this phone is on the same network.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF9CA3AF), fontSize: 14),
              ),
              if (linkLabel.isNotEmpty &&
                  !linkLabel.startsWith('Could not')) ...[
                const SizedBox(height: 8),
                Text(
                  linkLabel,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFF71717A),
                    fontSize: 12,
                  ),
                ),
              ],
              const Spacer(),
              FilledButton(onPressed: onRetry, child: const Text('Try again')),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onReconfigure,
                child: const Text('Find controller'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
