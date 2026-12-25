import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../controller_catalog.dart';
import '../controller_join_uri.dart';
import '../controller_lan_probe.dart';
import '../controller_profile.dart';
import '../controller_registry.dart';
import '../push_notify.dart';
import '../tailscale_platform.dart';
import 'join_qr_scan_screen.dart';
import '../app_setup_store.dart';
import '../automation_semantics.dart';
import '../lan_host.dart';
import '../wifi_smoker_discovery.dart';
import '../ble/ble_provision_client.dart';
import '../ble/cs1pot_ble_constants.dart';
import '../widgets/onboarding/chain_smoker_logo.dart';
import '../widgets/onboarding/onboarding_theme.dart';
import '../ble/ble_access.dart';
import '../onboarding_permissions.dart';
import '../onboarding_step.dart';
import '../widgets/onboarding/onboarding_widgets.dart';
import '../portal_smoker_push.dart';
import 'onboarding_completing_screen.dart';
import 'onboarding_permissions_screen.dart';
import 'onboarding_cell_phone_screen.dart';
import 'onboarding_portal_register_screen.dart';

enum _SetupStatusTone { idle, busy, error }

/// Why BLE setup was opened.
enum BleSetupMode { initial, addController }

/// Minimum WPA passphrase length we accept before sending to the controller.
const int _kMinWifiPassLen = 8;

/// First-run BLE provisioning: pick controller, confirm pair code, send Wi-Fi.
class BleSetupScreen extends StatefulWidget {
  const BleSetupScreen({
    super.key,
    required this.onComplete,
    this.allowSkip = false,
    this.autoScan = true,
    this.mode = BleSetupMode.initial,
    this.onWifiSmoker,
    this.onSkipToDemo,
    this.onSkipToManual,
    this.onExit,
  });

  final VoidCallback onComplete;
  final BleSetupMode mode;

  /// User chose Skip on first-run find-controller: open Control in demo mode.
  final Future<void> Function()? onSkipToDemo;

  /// Skip the scan and open the main screen to type a controller address.
  final Future<void> Function()? onSkipToManual;

  /// Leave the find screen and return to the cook screen.
  final Future<void> Function()? onExit;

  /// Connect to a controller found by the Wi-Fi (Bonjour) scan over the LAN.
  final Future<void> Function(WifiSmoker controller)? onWifiSmoker;
  final bool allowSkip;
  final bool autoScan;

  @override
  State<BleSetupScreen> createState() => _BleSetupScreenState();
}

class _BleSetupScreenState extends State<BleSetupScreen>
    with WidgetsBindingObserver {
  /// Setup owns the phone's Bluetooth link from initState to dispose. The
  /// cook link cannot scan, connect, disconnect or send commands meanwhile.
  late final BleProvisionClient _ble;
  final _ssid = TextEditingController();
  final _wifiPass = TextEditingController();

  String _status = 'Scan for CST1Pot-xxxx over Bluetooth.';
  _SetupStatusTone _statusTone = _SetupStatusTone.idle;
  bool _busy = false;
  /// A row was tapped. The scan must not clear this or start another connect.
  bool _connecting = false;
  String _shownScanSig = '';
  String _shownWifiSig = '';
  String? _connectedName;
  String? _lanHost;
  String? _smokerDisplayName;
  List<Cs1PotBleAdvert> _devices = [];
  int? _pairCode;
  bool _paired = false;
  bool _namingRouteOpen = false;
  bool _waitingNameAutoQueued = false;
  bool _pairNamingPending = false;
  List<String> _smokerNetworks = [];
  String? _selectedSsid;
  bool _wifiScanBusy = false;
  bool _wifiSheetOpen = false;
  /// First launch with nothing paired stays on the scanning view until this pass ends.
  bool _initialScanDone = false;
  bool _wifiAutoScanQueued = false;
  bool _wifiJoinInProgress = false;
  bool _controllerWifiProvisioned = false;
  /// Name is saved and LAN host is known, but portal sign-in comes before Wi-Fi scan UI.
  bool _wifiScanUiUnlocked = false;
  bool _permissionsChecked = false;
  bool _permissionsOk = false;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  final _wifiDiscovery = WifiSmokerDiscovery();
  String? _wifiConnecting;
  String? _connectingBleId;
  /// BLE advert tapped for connect (shows 6-hex id before [ _connectedName] is set).
  String? _selectedBleAdvertName;
  bool _stopBleScan = false;
  Completer<void>? _scanDone;

  /// Bonjour browse list on the find screen (OFF — duplicates saved profiles).
  /// Saved rows still re-link over Wi-Fi via stored IP / on-demand scan on tap.
  static const bool _lanWifiDiscoveryEnabled = false;

  List<ControllerProfile> _savedProfiles = [];

  /// Factory reset cleared Wi-Fi. Scan Bluetooth first; Bonjour will not see it.
  bool _freshController = false;

  /// True while the first-open scan is running, or a later scan is in progress.
  bool get _showingInitialScan =>
      _busy ||
      (widget.autoScan && !_initialScanDone) ||
      (_savedProfiles.isEmpty && _wifiDiscovery.scanning.value);

  @override
  void initState() {
    super.initState();
    _ble = BleProvisionClient.claimForSetup();
    _wifiDiscovery.controllers.addListener(_onWifiSmokers);
    _wifiDiscovery.scanning.addListener(_onWifiSmokers);
    WidgetsBinding.instance.addObserver(this);
    _adapterSub = FlutterBluePlus.adapterState.listen(_onAdapterState);
    if (!widget.autoScan) _initialScanDone = true;
    unawaited(_loadSavedProfiles());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootPermissions());
    });
  }

  Future<void> _loadSavedProfiles() async {
    await ControllerRegistry.instance.ensureLoaded();
    if (await AppSetupStore.loadMandatoryBleSetup()) {
      _freshController = true;
      if (!mounted) return;
      setState(() => _savedProfiles = []);
      return;
    }
    await ControllerRegistry.instance.warmAllControllerLanIps();
    final catalog = await ControllerCatalog.loadMerged(forcePortalFetch: true);
    final byKey = <String, ControllerProfile>{};
    for (final e in catalog) {
      if (e.deviceId.trim().isEmpty) continue;
      // Portal account rows are not paired on this phone. Listing them
      // blocks the first-open scan.
      if (e.portalOnly || !e.localProvisioned) continue;
      final p = e.profile;
      if (p == null || p.needsPairing || !p.phoneCanUseLocally()) continue;
      final k = LanHost.normalizeDeviceId(e.deviceId) ??
          e.deviceId.trim().toLowerCase();
      final portalLabel = e.label.trim();
      final useLabel = portalLabel.isNotEmpty &&
              !LanHost.deviceIdsMatch(portalLabel, e.deviceId)
          ? portalLabel
          : p.displayName;
      byKey[k] = ControllerProfile(
        deviceId: p.deviceId,
        displayName: useLabel,
        lanHost: p.lanHost ??
            LanHost.withLocalSuffix(
              LanHost.normalizeDeviceId(e.deviceId) ?? e.deviceId,
            ),
        bleVerified: p.bleVerified,
        manualLanIp: p.manualLanIp,
        tailnetHost: p.tailnetHost,
        mqttBroker: p.mqttBroker,
        mqttPort: p.mqttPort,
        mqttUser: p.mqttUser,
        mqttId: p.mqttId,
        discoveredLanIp: p.discoveredLanIp,
        needsPairing: p.needsPairing,
      );
    }
    if (!mounted) return;
    setState(() {
      _savedProfiles = byKey.values.toList()
        ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    });
  }

  Future<void> _bootPermissions() async {
    _freshController = await AppSetupStore.loadMandatoryBleSetup();
    final ok = await onboardingPermissionsGranted();
    if (!mounted) return;
    setState(() {
      _permissionsChecked = true;
      _permissionsOk = ok;
    });
    if (!_lanWifiDiscoveryEnabled) {
      unawaited(_clearLanWifiDiscovery());
    }
    if (ok && widget.autoScan) {
      _tryAutoScan();
    } else if (mounted) {
      setState(() => _initialScanDone = true);
    }
    if (ok) {
      await AppSetupStore.saveOnboardingStep(OnboardingStep.bleDiscover);
    }
  }

  void _onPermissionsGranted() {
    setState(() => _permissionsOk = true);
    unawaited(AppSetupStore.saveOnboardingStep(OnboardingStep.permissions));
    if (!_lanWifiDiscoveryEnabled) {
      unawaited(_clearLanWifiDiscovery());
    }
    if (widget.autoScan) _tryAutoScan();
  }

  void _onAdapterState(BluetoothAdapterState state) {
    if (state != BluetoothAdapterState.on || !mounted) return;
    if (!_permissionsOk || _paired || _busy || _connectedName != null) return;
    if (_statusTone == _SetupStatusTone.error &&
        _status.toLowerCase().contains('bluetooth')) {
      if (widget.autoScan) _tryAutoScan();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_recheckPermissionsOnResume());
    }
  }

  Future<void> _recheckPermissionsOnResume() async {
    if (!_permissionsChecked) return;
    final ok = await onboardingPermissionsGranted();
    if (!mounted) return;
    if (!ok) {
      setState(() => _permissionsOk = false);
      return;
    }
    if (!_permissionsOk) {
      setState(() => _permissionsOk = true);
    }
    if (_permissionsOk && !_paired && widget.autoScan) {
      _tryAutoScan();
    }
  }

  void _tryAutoScan() {
    if (!_permissionsOk || _paired || _busy) return;
    if (_connectedName != null && !_paired) return;
    unawaited(_runInitialScan());
  }

  Future<void> _runInitialScan() async {
    try {
      if (_freshController) {
        if (_lanWifiDiscoveryEnabled) {
          _scanWifi();
        }
        await _runBleScanOnly(timeout: const Duration(seconds: 12));
      } else if (_lanWifiDiscoveryEnabled) {
        await _wifiFirstThenBleScan();
      } else {
        await _runBleScanOnly();
      }
    } finally {
      if (mounted) setState(() => _initialScanDone = true);
    }
  }

  /// Home Wi-Fi discovery first; short BLE scan after 5 s if still not connected.
  Future<void> _wifiFirstThenBleScan() async {
    if (!_permissionsOk || _paired || _busy) return;
    if (_lanWifiDiscoveryEnabled) {
      _scanWifi();
    }
    try {
      await ensureBleReady();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _setStatus(
        'Looking for your controller on Wi-Fi…',
        tone: _SetupStatusTone.busy,
      );
    });
    await Future<void>.delayed(const Duration(seconds: 5));
    if (!mounted || _paired || _busy || _connecting || _wifiConnecting != null || _connectedName != null) {
      return;
    }
    await _runBleScanOnly();
  }

  void _setStatus(String message, {_SetupStatusTone? tone}) {
    _status = message;
    if (tone != null) {
      _statusTone = tone;
    } else if (message.contains('Settings') ||
        message.contains('not found') ||
        message.contains('Unexpected')) {
      _statusTone = _SetupStatusTone.error;
    } else if (_busy) {
      _statusTone = _SetupStatusTone.busy;
    } else {
      _statusTone = _SetupStatusTone.idle;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _adapterSub?.cancel();
    _wifiDiscovery.controllers.removeListener(_onWifiSmokers);
    _wifiDiscovery.scanning.removeListener(_onWifiSmokers);
    _wifiDiscovery.dispose();
    unawaited(_ble.releaseFromSetup());
    _ssid.dispose();
    _wifiPass.dispose();
    super.dispose();
  }

  bool _isBluetoothPowerMessage(String msg) {
    final m = msg.toLowerCase();
    return m.contains('turn on bluetooth') ||
        m.contains('bluetooth is off') ||
        m.contains('adapter is off') ||
        m.contains('bad state: turn on');
  }

  String _formatError(Object e) {
    if (e is StateError) return e.message;
    if (BleProvisionClient.isStalePhoneBond(e) ||
        BleProvisionClient.isPairingRefused(e)) {
      return BleProvisionClient.pairFailureMessage(e, '');
    }
    final s = e.toString();
    if (s.contains('Timed out') || s.contains('fbp-code: 1')) {
      return 'Could not connect. Tap the controller again and stay next to it.';
    }
    if (s.contains('fbp-code: 6') ||
        s.contains('Device is disconnected') ||
        s.contains('not connected')) {
      return 'Could not open a link. Stay next to the controller and tap it again.';
    }
    if (s.startsWith('Bad state: ')) return s.substring(11);
    return s;
  }

  Future<void> _retryScanAfterBtDelay() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted && !_paired && !_busy) {
      _loadDeviceList();
    }
  }

  Future<void> _selectNetwork(String ssid) async {
    _selectedSsid = ssid;
    _ssid.text = ssid;
    final stored = await AppSetupStore.loadWifiPassForSsid(ssid);
    if (stored != null && stored.isNotEmpty) {
      _wifiPass.text = stored;
    }
    if (mounted) setState(() {});
  }

  void _queueWifiAutoScan() {
    if (_controllerWifiProvisioned) return;
    if (_wifiJoinInProgress) return;
    if (_wifiAutoScanQueued || _wifiScanBusy || _wifiSheetOpen) return;
    if (!_paired || _lanHost == null || _lanHost!.trim().isEmpty) return;
    _wifiAutoScanQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _wifiAutoScanQueued = false;
      if (!mounted) return;
      await _runSmokerWifiScanAndSheet();
    });
  }

  void _retrySmokerWifiScan() {
    if (_wifiScanBusy || _wifiJoinInProgress || !_paired) return;
    if (_lanHost == null || _lanHost!.trim().isEmpty) return;
    setState(() => _setStatus('', tone: _SetupStatusTone.idle));
    unawaited(_runSmokerWifiScanAndSheet(forceRescan: true));
  }

  Future<void> _runSmokerWifiScanAndSheet({bool forceRescan = false}) async {
    if (_lanHost == null || _lanHost!.trim().isEmpty) {
      if (_connectedName != null) {
        await _resumeSmokerNaming(_connectedName!);
      }
      if (_lanHost == null || _lanHost!.trim().isEmpty) return;
    }
    if (_wifiScanBusy) return;
    setState(() {
      _wifiScanBusy = true;
      _setStatus(
        'Scanning 2.4 GHz Wi-Fi near the controller...',
        tone: _SetupStatusTone.busy,
      );
    });
    var showSheet = false;
    try {
      final step = _ble.controllerStep;
      if (forceRescan) {
        await _ble.acknowledgeStep(
          PanelSetupStep.discoveringWifiNetworks,
          timeout: const Duration(seconds: 15),
        );
      } else if (step != PanelSetupStep.discoveringWifiNetworks &&
          step != PanelSetupStep.chooseWifiOnPhone) {
        await _ble.acknowledgeStep(
          PanelSetupStep.discoveringWifiNetworks,
          timeout: const Duration(seconds: 15),
        );
      }
      final nets = await _ble.scanSmokerWifiNetworks(forceRescan: forceRescan);
      if (!mounted) return;
      showSheet = true;
      setState(() {
        _smokerNetworks = nets;
        if (nets.isNotEmpty) {
          _selectedSsid = nets.first;
          _ssid.text = nets.first;
        } else {
          _selectedSsid = null;
          _ssid.clear();
        }
        _setStatus(
          nets.isEmpty
              ? 'No networks found. Enter a 2.4 GHz name manually or rescan.'
              : 'Pick a network the controller can see, then enter its password.',
        );
      });
      if (_selectedSsid != null) {
        await _selectNetwork(_selectedSsid!);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _setStatus(_formatError(e), tone: _SetupStatusTone.error);
      });
    } finally {
      if (mounted) setState(() => _wifiScanBusy = false);
    }
    if (showSheet && mounted) await _showWifiProvisionSheet();
  }

  Future<void> _showWifiProvisionSheet() async {
    if (!mounted || !_paired) return;
    setState(() => _wifiSheetOpen = true);
    final sent = await Navigator.of(context).push<bool>(
      onboardingPageRoute<bool>(
        _WifiProvisionPage(
          smokerName: _smokerDisplayName ?? _connectedName ?? 'controller',
          networks: List<String>.from(_smokerNetworks),
          selectedSsid: _selectedSsid,
          ssidController: _ssid,
          passController: _wifiPass,
          onRescan: () => _ble.scanSmokerWifiNetworks(forceRescan: true),
        ),
      ),
    );
    if (!mounted) return;
    _selectedSsid = _ssid.text.trim().isEmpty ? null : _ssid.text.trim();
    setState(() {
      _wifiSheetOpen = false;
      if (sent != true && _smokerNetworks.isEmpty) {
        _setStatus(
          'Controller scan found no 2.4 GHz networks. Type your network name below or rescan.',
          tone: _SetupStatusTone.idle,
        );
      }
    });
    if (sent == true) {
      await _sendAndApplyWifi();
    } else {
      _queueWifiAutoScan();
    }
  }

  void _queueWaitingNamePage() {
    if (_waitingNameAutoQueued ||
        _namingRouteOpen ||
        _pairNamingPending ||
        _connectedName == null) {
      return;
    }
    if (_lanHost != null && _lanHost!.trim().isNotEmpty) return;
    _waitingNameAutoQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _waitingNameAutoQueued = false;
      if (!mounted || _namingRouteOpen) return;
      final bleName = _connectedName;
      if (bleName == null || !_paired) return;
      if (_lanHost != null && _lanHost!.trim().isNotEmpty) return;
      await _resumeSmokerNaming(bleName);
    });
  }

  Future<_SmokerNameResult?> _showSmokerNamePage(
    String bleAdvertName, {
    bool redo = false,
  }) async {
    if (!mounted || _namingRouteOpen) return null;
    _namingRouteOpen = true;
    try {
      return await Navigator.of(context).push<_SmokerNameResult>(
        onboardingPageRoute<_SmokerNameResult>(
          _SmokerNamePage(
            bleAdvertName: bleAdvertName,
            ble: _ble,
            redo: redo,
            prefillFromActiveSlot:
                widget.mode != BleSetupMode.addController && !redo,
          ),
        ),
      );
    } finally {
      _namingRouteOpen = false;
    }
  }

  /// After Allow: name the controller, then scan 2.4 GHz Wi-Fi and provision.
  Future<void> _afterBlePairing(String bleAdvertName) async {
    if (!mounted) return;
    _pairNamingPending = true;
    setState(() {
      _paired = true;
      _connectedName = bleAdvertName;
      _setStatus('Name your controller', tone: _SetupStatusTone.idle);
    });
    await AppSetupStore.saveOnboardingStep(OnboardingStep.blePair);
    final named = await _showSmokerNamePage(bleAdvertName);
    if (!mounted) return;
    if (named == null) {
      _pairNamingPending = false;
      setState(() {
        _setStatus(
          'Pick a name to continue Wi-Fi setup.',
          tone: _SetupStatusTone.idle,
        );
      });
      return;
    }
    await AppSetupStore.saveOnboardingStep(OnboardingStep.smokerName);
    await _beginWifiSetup(bleAdvertName, named);
    _pairNamingPending = false;
  }

  Future<void> _resumeSmokerNaming(String bleAdvertName) async {
    final named = await _showSmokerNamePage(bleAdvertName);
    if (!mounted || named == null) return;
    await AppSetupStore.saveOnboardingStep(OnboardingStep.smokerName);
    await _beginWifiSetup(bleAdvertName, named);
  }

  Future<void> _beginWifiSetup(String bleAdvertName, _SmokerNameResult named) async {
    if (!mounted) return;
    _wifiScanUiUnlocked = false;
    await AppSetupStore.clearLastLanIp();
    await AppSetupStore.saveSmokerDisplayName(named.displayLabel);
    await AppSetupStore.saveHostFromBle(named.displayHost);
    setState(() {
      _connectedName = bleAdvertName;
      _lanHost = named.displayHost;
      _smokerDisplayName = named.displayLabel;
      _setStatus('Link Online portal account...', tone: _SetupStatusTone.busy);
    });
    try {
      await _ble.syncGrillCanonicalIdentity(bleAdvertName);
      await _ble.sendCfg('SMOKER_NAME', named.displayLabel);
      await _ble.sendCfg('SETUP_STEP', PanelSetupStep.onlineAccount);
    } catch (_) {}
    if (!mounted) return;
    await AppSetupStore.saveOnboardingStep(OnboardingStep.cellPhone);
    if (!mounted) return;
    setState(() {
      _setStatus('Cell phone number...', tone: _SetupStatusTone.idle);
    });
    final phoneOk = await Navigator.of(context).push<bool>(
      onboardingPageRoute<bool>(
        const OnboardingCellPhoneScreen(),
      ),
    );
    if (!mounted) return;
    if (phoneOk != true) {
      setState(() {
        _setStatus(
          'Enter a cell phone number to continue.',
          tone: _SetupStatusTone.idle,
        );
      });
      return;
    }
    await AppSetupStore.saveOnboardingStep(OnboardingStep.portalAccount);
    var current = named;
    while (mounted) {
    final proceed = await Navigator.of(context).push<Object?>(
      onboardingPageRoute<Object?>(
        OnboardingPortalRegisterScreen(
          hostname: current.displayHost,
          bleClient: _ble,
          continueToWifiOnSuccess: true,
          onFinished: () {},
        ),
      ),
    );
    if (!mounted) return;
    if (proceed == 'rename') {
      final again = await _showSmokerNamePage(bleAdvertName, redo: true);
      if (!mounted || again == null) return;
      current = again;
      await AppSetupStore.saveSmokerDisplayName(again.displayLabel);
      await AppSetupStore.saveHostFromBle(again.displayHost);
      setState(() {
        _lanHost = again.displayHost;
        _smokerDisplayName = again.displayLabel;
        _setStatus('Link Online portal account...', tone: _SetupStatusTone.busy);
      });
      continue;
    }
    if (proceed == 'skip') {
      setState(() {
        _setStatus(
          'Waiting for the controller to confirm the Wi-Fi step...',
          tone: _SetupStatusTone.busy,
        );
      });
      final acked = await _ble.acknowledgeStep(PanelSetupStep.discoveringWifiNetworks);
      if (!mounted) return;
      if (!acked) {
        setState(() {
          _setStatus(
            'The controller is still waiting for the online account step. Stay next to it and try again.',
            tone: _SetupStatusTone.error,
          );
        });
        return;
      }
      _wifiScanUiUnlocked = true;
      setState(() {
        _setStatus('Scanning Wi-Fi near the controller...', tone: _SetupStatusTone.busy);
      });
      await AppSetupStore.saveOnboardingStep(OnboardingStep.wifiScan);
      await _runSmokerWifiScanAndSheet();
      return;
    }
    if (proceed != true) {
      setState(() {
        _setStatus(
          'The controller is still waiting for the online account step.',
          tone: _SetupStatusTone.idle,
        );
      });
      return;
    }
    setState(() {
      _setStatus(
        'Waiting for the controller to confirm the Wi-Fi step...',
        tone: _SetupStatusTone.busy,
      );
    });
    final acked = await _ble.acknowledgeStep(PanelSetupStep.discoveringWifiNetworks);
    if (!mounted) return;
    if (!acked) {
      setState(() {
        _setStatus(
          'The controller is still waiting for the online account step. Stay next to it and try again.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    _wifiScanUiUnlocked = true;
    setState(() {
      _setStatus('Scanning Wi-Fi near the controller...', tone: _SetupStatusTone.busy);
    });
    await AppSetupStore.saveOnboardingStep(OnboardingStep.wifiScan);
    await _runSmokerWifiScanAndSheet();
    return;
    }
  }

  void _onWifiSmokers() {
    if (!mounted) return;
    final sig = _wifiDiscovery.controllers.value
            .map((w) => '${w.hostname}|${w.ip}|${w.name}')
            .join(',') +
        (_wifiDiscovery.scanning.value ? '|scan' : '');
    if (sig == _shownWifiSig) return;
    _shownWifiSig = sig;
    setState(() {});
  }

  void _scanWifi() {
    if (!_lanWifiDiscoveryEnabled || widget.onWifiSmoker == null) return;
    unawaited(_scanWifiWithPermissions());
  }

  Future<void> _scanWifiWithPermissions() async {
    if (!await refreshOnboardingPermissionsForLanDiscovery()) {
      if (!mounted) return;
      setState(() {
        _permissionsOk = false;
        _setStatus(
          'Allow Local Network in Settings to find controllers on Wi-Fi.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    await _wifiDiscovery.scan(
      allowSavedHostFallback: true,
    );
  }

  Future<void> _clearLanWifiDiscovery() async {
    await _wifiDiscovery.stop();
    _wifiDiscovery.controllers.value = const [];
  }

  void _clearPairingDiscoveryUi() {
    _devices = [];
    _pairCode = null;
    _connectedName = null;
    _wifiConnecting = null;
  }

  void _setScanStatusAfterBleScan(List<Cs1PotBleAdvert> devices) {
    if (devices.isEmpty) {
      _setStatus(
        'No Chain Smoker found. Stay near the controller and scan again.',
        tone: _SetupStatusTone.error,
      );
      return;
    }
    _setStatus(
      'Tap the controller you want to set up.',
      tone: _SetupStatusTone.idle,
    );
  }

  Future<void> _runBleScanOnly({Duration timeout = const Duration(seconds: 4)}) async {
    if (_busy || _connecting) return;
    final done = Completer<void>();
    _scanDone = done;
    setState(() {
      _clearPairingDiscoveryUi();
      _busy = true;
      _setStatus(
        'Searching for Bluetooth devices...',
        tone: _SetupStatusTone.busy,
      );
    });
    try {
      await _ble.disconnect();
      _stopBleScan = false;
      _shownScanSig = '';
      final devices = await _ble.scanNearby(
        timeout: timeout,
        onUpdate: _showScanHits,
        shouldStop: () => _stopBleScan,
      );
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _setScanStatusAfterBleScan(devices);
      });
    } on StateError catch (e) {
      if (!mounted) return;
      if (_isBluetoothPowerMessage(e.message)) {
        setState(() {
          _setStatus('Preparing Bluetooth...', tone: _SetupStatusTone.busy);
        });
        _retryScanAfterBtDelay();
        return;
      }
      setState(() => _setStatus(e.message, tone: _SetupStatusTone.error));
    } catch (e) {
      if (!mounted) return;
      final msg = _formatError(e);
      if (_isBluetoothPowerMessage(msg)) {
        setState(() {
          _setStatus('Preparing Bluetooth...', tone: _SetupStatusTone.busy);
        });
        _retryScanAfterBtDelay();
        return;
      }
      setState(() => _setStatus(msg, tone: _SetupStatusTone.error));
    } finally {
      if (!done.isCompleted) done.complete();
      if (identical(_scanDone, done)) _scanDone = null;
      if (mounted) {
        setState(() {
          if (!_connecting) _busy = false;
        });
      }
    }
  }

  void _showScanHits(List<Cs1PotBleAdvert> found) {
    if (!mounted || found.isEmpty || _connecting) return;
    final sig = found.map((d) => '${d.device.remoteId.str}|${d.name}').join(',');
    if (sig == _shownScanSig) return;
    _shownScanSig = sig;
    setState(() {
      _devices = found;
      _setScanStatusAfterBleScan(found);
    });
  }

  void _stopScanForSelection() {
    _stopBleScan = true;
    unawaited(FlutterBluePlus.stopScan());
  }

  String? get _unitMac6 {
    for (final raw in [_lanHost, _connectedName, _selectedBleAdvertName]) {
      final m = LanHost.grillMacSuffix6(raw);
      if (m != null) return m;
    }
    return null;
  }

  void _tapAdvert(Cs1PotBleAdvert picked) {
    if (_connecting) return;
    _connecting = true;
    _connectingBleId = picked.device.remoteId.str;
    _selectedBleAdvertName = picked.name;
    _stopScanForSelection();
    setState(() {
      _busy = true;
      _setStatus(
        'Connecting to ${picked.name} over Bluetooth.',
        tone: _SetupStatusTone.busy,
      );
    });
    unawaited(_connectAdvert(picked));
  }

  /// Android drops a connect that starts while a scan is still up, and that
  /// attempt then sits until the 20 s connect timeout. Wait until this scan
  /// has actually stopped before opening the link.
  Future<void> _waitUntilScanIdle() async {
    final done = _scanDone;
    if (done != null && !done.isCompleted) {
      try {
        await done.future.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (FlutterBluePlus.isScanningNow) {
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  Future<void> _loadDeviceList() async {
    if (_busy || _connecting || !_permissionsOk) return;
    final done = Completer<void>();
    _scanDone = done;
    unawaited(_loadSavedProfiles());
    if (_lanWifiDiscoveryEnabled) {
      await _clearLanWifiDiscovery();
      _scanWifi();
    } else {
      await _clearLanWifiDiscovery();
    }
    setState(() {
      _clearPairingDiscoveryUi();
      _busy = true;
      _setStatus(
        _lanWifiDiscoveryEnabled
            ? 'Scanning for your controller on Wi-Fi and Bluetooth…'
            : 'Searching for Bluetooth devices...',
        tone: _SetupStatusTone.busy,
      );
    });
    try {
      await _ble.disconnect();
      _stopBleScan = false;
      _shownScanSig = '';
      final devices = await _ble.scanNearby(
        onUpdate: _showScanHits,
        shouldStop: () => _stopBleScan,
      );
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _setScanStatusAfterBleScan(devices);
      });
    } on StateError catch (e) {
      if (!mounted) return;
      if (_isBluetoothPowerMessage(e.message)) {
        setState(() {
          _setStatus('Preparing Bluetooth...', tone: _SetupStatusTone.busy);
        });
        _retryScanAfterBtDelay();
        return;
      }
      setState(() => _setStatus(e.message, tone: _SetupStatusTone.error));
    } catch (e) {
      if (!mounted) return;
      final msg = _formatError(e);
      if (_isBluetoothPowerMessage(msg)) {
        setState(() {
          _setStatus('Preparing Bluetooth...', tone: _SetupStatusTone.busy);
        });
        _retryScanAfterBtDelay();
        return;
      }
      setState(() => _setStatus(msg, tone: _SetupStatusTone.error));
    } finally {
      if (!done.isCompleted) done.complete();
      if (identical(_scanDone, done)) _scanDone = null;
      if (mounted) {
        setState(() {
          if (!_connecting) _busy = false;
        });
      }
    }
  }

  Future<void> _connectAdvert(Cs1PotBleAdvert picked) async {
    if (!picked.isChainsmoker) {
      _connecting = false;
      setState(() {
        _setStatus(
          'Choose the Chain Smoker (CST1Pot-xxxx).',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    _connecting = true;
    _stopScanForSelection();
    await _waitUntilScanIdle();
    if (!mounted) {
      _connecting = false;
      return;
    }
    setState(() {
      _busy = true;
      _connectedName = null;
      _pairCode = null;
      _paired = false;
      _smokerNetworks = [];
      _selectedSsid = null;
      _ssid.clear();
      _setStatus(
        'Please wait — opening a Bluetooth link to ${picked.name}.',
        tone: _SetupStatusTone.busy,
      );
    });
    String? pairedName;
    try {
      final name = await _ble.connectTo(
        picked.device,
        scanAdvertName: picked.name,
      );
      if (Cs1PotBle.lanHostFromAdvert(name) == null) {
        setState(() {
          _setStatus(
            'Unexpected BLE name $name (expected CST1Pot-XXXX).',
            tone: _SetupStatusTone.error,
          );
        });
        return;
      }
      setState(() {
        _setStatus(
          'Please wait — asking the controller for a pairing code.',
          tone: _SetupStatusTone.busy,
        );
      });
      final code = await _ble.readPairCode();
      if (!mounted) return;
      setState(() {
        _connectedName = name;
        if (code == BleProvisionClient.pairCodeNotNeeded) {
          // This phone is already paired with the controller.
          _pairCode = null;
          _setStatus(
            'Please wait — the controller knows this phone.',
            tone: _SetupStatusTone.busy,
          );
        } else {
          _pairCode = code;
          _setStatus(
            'Check that ${BleProvisionClient.formatPairCode(code)} is on the panel and the phone. '
            'Tap Allow on the panel, then Pair on the phone.',
            tone: _SetupStatusTone.busy,
          );
        }
      });
      await _ble.waitUntilPaired();
      pairedName = name;
    } on StateError catch (e) {
      if (!mounted) return;
      if (_isBluetoothPowerMessage(e.message)) {
        setState(() {
          _setStatus('Preparing Bluetooth...', tone: _SetupStatusTone.busy);
        });
        _retryScanAfterBtDelay();
        return;
      }
      setState(() => _setStatus(e.message, tone: _SetupStatusTone.error));
    } catch (e) {
      if (!mounted) return;
      final msg = _formatError(e);
      if (_isBluetoothPowerMessage(msg)) {
        setState(() {
          _setStatus('Preparing Bluetooth...', tone: _SetupStatusTone.busy);
        });
        _retryScanAfterBtDelay();
        return;
      }
      setState(() => _setStatus(msg, tone: _SetupStatusTone.error));
    } finally {
      _connecting = false;
      if (mounted) {
        setState(() {
          _busy = false;
          _connectingBleId = null;
        });
      }
    }
    if (pairedName != null && mounted) {
      await _afterBlePairing(pairedName);
    }
  }

  Future<void> _scanJoinQr() async {
    if (widget.mode != BleSetupMode.addController) return;
    if (_busy || _connecting || _paired) return;
    var cam = await Permission.camera.status;
    if (!cam.isGranted && !cam.isPermanentlyDenied && !cam.isRestricted) {
      cam = await Permission.camera.request();
    }
    if (!mounted) return;
    if (!cam.isGranted) {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final open = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Camera access'),
            content: const Text(
              'Camera access is required to scan a QR code. Enable Camera for this app in Settings.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Settings'),
              ),
            ],
          ),
        );
        if (open == true) await openAppSettings();
      }
      if (!mounted) return;
      setState(() {
        _setStatus(
          'Camera access is required to scan a QR code.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const JoinQrScanScreen()),
    );
    if (!mounted || raw == null) return;
    final join = ControllerJoinUri.parse(raw);
    if (join == null) {
      setState(() {
        _setStatus(
          'That QR code is not a controller join.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    _stopScanForSelection();
    setState(() {
      _busy = true;
      _setStatus(
        'Looking for the controller on Wi-Fi.',
        tone: _SetupStatusTone.busy,
      );
    });
    if (!await refreshOnboardingPermissionsForLanDiscovery()) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _setStatus(
          'Allow Local Network in Settings to find controllers on Wi-Fi.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    final ip = await _wifiAddressForJoin(join);
    if (!mounted) return;
    if (ip == null) {
      setState(() {
        _busy = false;
        _setStatus(
          'The controller was not found on Wi-Fi. Use the same network as the controller, then scan the QR code again.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    final saved = await ControllerRegistry.instance.saveSharedJoin(
      deviceId: join.deviceId,
      displayName: join.displayName,
    );
    if (!mounted) return;
    if (!saved) {
      setState(() {
        _busy = false;
        _setStatus(
          'Could not save this controller on the phone.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    await ControllerRegistry.instance.noteDiscoveredLanIp(join.deviceId, ip);
    unawaited(PushNotify.instance.register());
    widget.onComplete();
  }

  /// Address of this controller on the phone's Wi-Fi. Does not open Bluetooth.
  Future<String?> _wifiAddressForJoin(ControllerJoin join) async {
    await TailscalePlatform.primeLocalNetwork();
    final host = LanHost.withLocalSuffix(join.deviceId);
    String? ip;
    for (final row in _wifiDiscovery.controllers.value) {
      if (!LanHost.deviceIdsMatch(row.hostname, join.deviceId)) continue;
      if (LanHost.isIpv4(row.ip)) {
        ip = row.ip.trim();
        break;
      }
    }
    ip ??= await TailscalePlatform.resolveLanIpv4(host);
    if (ip == null || !LanHost.isIpv4(ip)) return null;
    final split = LanHost.isSplitRadioId(join.deviceId);
    if (!await ControllerLanProbe.tcpReachable(ip, splitUnit: split)) {
      return null;
    }
    return ip;
  }

  Future<void> _sendAndApplyWifi() async {
    if (!_paired) {
      setState(() {
        _setStatus('Pair with the controller first.', tone: _SetupStatusTone.error);
      });
      return;
    }
    final ssid = _ssid.text.trim();
    final pass = _wifiPass.text;
    if (ssid.isEmpty) {
      setState(() {
        _setStatus(
          'Wi-Fi network name is required.',
          tone: _SetupStatusTone.error,
        );
      });
      await _showWifiProvisionSheet();
      return;
    }
    if (pass.length < _kMinWifiPassLen) {
      setState(() {
        _setStatus(
          'Wi-Fi password must be at least $_kMinWifiPassLen characters.',
          tone: _SetupStatusTone.error,
        );
      });
      await _showWifiProvisionSheet();
      return;
    }
    final host = _lanHost?.trim() ?? '';
    if (host.isEmpty) {
      setState(() {
        _setStatus(
          'LAN host unknown. Scan and pair again.',
          tone: _SetupStatusTone.error,
        );
      });
      return;
    }
    if (!mounted) return;
    setState(() => _wifiJoinInProgress = true);
    await AppSetupStore.saveOnboardingStep(OnboardingStep.wifiProvision);
    final completed = await Navigator.of(context).push<bool>(
      onboardingPageRoute<bool>(
        OnboardingCompletingScreen(
          showSecondsCountdown: false,
          footerWhileWorking: 'Waiting for the controller to join Wi-Fi...',
          subtitle: Cs1PotBle.isSplitHost(host)
              ? 'Sending Wi-Fi to the controller.'
              : 'Sending Wi-Fi to your controller.',
          onWork: () async {
            await _ble.ensureProvisionConnection();
            await Future<void>.delayed(const Duration(milliseconds: 400));
            await _ble.sendCfg('WIFI_SSID', ssid);
            await Future<void>.delayed(const Duration(milliseconds: 150));
            await _ble.sendCfg('WIFI_PASS', pass);
            await AppSetupStore.saveWifiForSsid(ssid, pass);
            if (_smokerDisplayName != null && _smokerDisplayName!.isNotEmpty) {
              await AppSetupStore.saveSmokerDisplayName(_smokerDisplayName!);
            }
            // The monolith reboots on CFG APPLY. Read its broker login first.
            // The C5 radio has no on-controller broker; Wi-Fi is the handoff.
            ({String user, String pass})? creds;
            if (!Cs1PotBle.isSplitHost(host)) {
              try {
                creds = await _ble.queryLocalMqttCreds();
              } catch (_) {
                throw StateError(
                  'Could not read LAN MQTT login over Bluetooth. '
                  'Stay paired (Allow on the panel) and retry.',
                );
              }
            }
            final grillId = LanHost.canonicalUnitHost(
                  savedHost: host,
                  grillLanHostname: host,
                ) ??
                LanHost.mqttDeviceIdFromDisplayHost(host) ??
                host;
            if (creds != null && LanHost.looksLikeUnitHost(grillId)) {
              await AppSetupStore.saveLocalMqttCreds(
                grillId,
                user: creds.user,
                pass: creds.pass,
              );
            }
            await AppSetupStore.clearLastLanIp();
            await AppSetupStore.saveUserChoseCelsius(false);
            await _ble.ensureProvisionConnection();
            await Future<void>.delayed(const Duration(milliseconds: 600));
            await _ble.applyWifi();
            final lanIp = await _ble.finishAfterWifiProvision();
            await AppSetupStore.saveLastLanIp(lanIp);
            await ControllerRegistry.instance.noteDiscoveredLanIp(grillId, lanIp);
            await ControllerRegistry.instance.completeControllerProvision(
              deviceId: grillId,
              host: host,
              displayName: _smokerDisplayName,
              lanIp: lanIp,
              mqttId: LanHost.mqttDeviceIdFromDisplayHost(host),
            );
            final pushed = await AppSetupStore.loadGrillPortalCredsPushed(grillId);
            if (!Cs1PotBle.isSplitHost(host) && pushed != true) {
              final prefs = await AppSetupStore.loadNetworkPrefs();
              final broker = prefs['mqttBroker']?.trim() ?? '';
              final user = prefs['mqttUser']?.trim() ?? '';
              final pass = prefs['mqttPass'] ?? '';
              final mqttId = prefs['mqttId']?.trim() ?? '';
              final port = int.tryParse(prefs['mqttPort'] ?? '') ?? 8884;
              if (broker.isNotEmpty &&
                  user.isNotEmpty &&
                  pass.isNotEmpty &&
                  mqttId.isNotEmpty) {
                try {
                  await PortalSmokerPush.pushCloudMqttCreds(
                    unitHost: host,
                    creds: {
                      'mqtt_broker': broker,
                      'mqtt_port': port,
                      'mqtt_username': user,
                      'mqtt_password': pass,
                      'mqtt_device_id': mqttId,
                    },
                    options: PortalSmokerPush.signInPush,
                    preferredLanBroker: grillId,
                  );
                  await AppSetupStore.saveGrillPortalCredsPushed(grillId, true);
                } catch (_) {}
              }
            }
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _wifiJoinInProgress = false);
    if (completed != true) {
      await _runSmokerWifiScanAndSheet(forceRescan: true);
      return;
    }
    setState(() => _controllerWifiProvisioned = true);
    widget.onComplete();
  }

  Future<void> _exitFind() async {
    _stopBleScan = true;
    try {
      await _ble.disconnect();
    } catch (_) {}
    if (!mounted) return;
    final leave = widget.onExit;
    if (leave != null) {
      await leave();
    }
  }

  Future<void> _skipAndConnect() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: OnboardingTheme.fieldFill,
          title: const Text(
            'Skip scan?',
            style: TextStyle(color: OnboardingTheme.text),
          ),
          content: const Text(
            'Open the main screen without pairing. Demo mode stays on this phone. '
            'Enter manually to type the controller address.',
            style: TextStyle(color: OnboardingTheme.muted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('demo'),
              child: const Text('Demo mode'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: const Text('Enter manually'),
            ),
          ],
        );
      },
    );
    if (choice == null || !mounted) return;
    try {
      await _ble.disconnect();
    } catch (_) {}
    if (!mounted) return;
    if (choice == 'manual') {
      final enter = widget.onSkipToManual;
      if (enter != null) {
        await enter();
        return;
      }
    }
    final enterDemo = widget.onSkipToDemo;
    if (enterDemo != null) {
      await enterDemo();
      return;
    }
    setState(() {
      _setStatus(
        'Bluetooth setup is required to learn this controller\'s hostname.',
        tone: _SetupStatusTone.error,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_permissionsChecked) {
      return const Scaffold(
        backgroundColor: OnboardingTheme.bg,
        body: Center(
          child: CircularProgressIndicator(color: OnboardingTheme.accent),
        ),
      );
    }
    if (!_permissionsOk) {
      return OnboardingPermissionsScreen(onGranted: _onPermissionsGranted);
    }

    Widget wrapMac(Widget child) =>
        OnboardingUnitMacScope(mac6: _unitMac6, child: child);

    final pairing = _pairCode != null && !_paired;
    final pairingFailed = pairing && _statusTone == _SetupStatusTone.error;
    final controllers = _devices.where((d) => d.isChainsmoker).toList();
    final waitingForName = _paired && (_lanHost == null || _lanHost!.trim().isEmpty);
    if (waitingForName) {
      _queueWaitingNamePage();
    }
    final portalBeforeWifi = _paired &&
        !_wifiScanUiUnlocked &&
        !_controllerWifiProvisioned &&
        _lanHost != null &&
        _lanHost!.trim().isNotEmpty;
    final wifiScanPhase = _wifiScanUiUnlocked &&
        !_controllerWifiProvisioned &&
        _paired &&
        _lanHost != null &&
        _lanHost!.trim().isNotEmpty &&
        !_wifiSheetOpen;
    final title = pairing
        ? 'Found ${_connectedName ?? 'Chain Smoker'}'
        : wifiScanPhase
            ? 'Scan Wi-Fi networks'
            : portalBeforeWifi
                ? 'Online portal account'
            : waitingForName
                ? 'Controller connected'
                : (_paired ? 'Controller connected' : 'Find your Chain Smoker');
    final subtitle = pairing
        ? 'Code ${BleProvisionClient.formatPairCode(_pairCode!)} must match the panel. Tap Allow on the panel, then Pair on the phone.'
        : wifiScanPhase
            ? (_wifiScanBusy
                ? 'Scanning for available Wi-Fi networks near the controller.'
                : 'Opening Wi-Fi list from the controller...')
            : portalBeforeWifi
                ? 'Sign in or create a Chain Smoker online account. Wi-Fi setup is next.'
            : waitingForName
                ? 'Name your controller, then link your online account.'
                : 'Use Bluetooth to find and pair your controller.';

    return wrapMac(
      OnboardingScaffold(
      leading: !_paired
          ? TextButton(
              onPressed: _exitFind,
              child: const Text('Close', style: OnboardingTheme.linkStyle),
            )
          : null,
      trailing: widget.allowSkip
          ? TextButton(
              onPressed: _skipAndConnect,
              child: const Text('Skip', style: OnboardingTheme.linkStyle),
            )
          : (!pairing && !_paired)
              ? TextButton(
                  onPressed: (_busy || _connecting) ? null : _loadDeviceList,
                  child: Text(
                    controllers.isEmpty
                        ? 'Scan again'
                        : 'Rescan',
                    style: OnboardingTheme.linkStyle,
                  ),
                )
              : null,
      title: title,
      subtitle: subtitle,
      body: Column(
        children: [
          if (pairing) ...[
            const Spacer(),
            const ChainSmokerLogo(height: 180, width: 320),
            const SizedBox(height: 24),
            Text(
              BleProvisionClient.formatPairCode(_pairCode!),
              style: const TextStyle(
                color: OnboardingTheme.text,
                fontSize: 44,
                fontWeight: FontWeight.w700,
                letterSpacing: 10,
              ),
            ),
            const Spacer(),
          ] else if (_paired) ...[
            const Spacer(),
            if (wifiScanPhase && _wifiScanBusy)
              const SizedBox(
                width: 88,
                height: 88,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: OnboardingTheme.accent,
                ),
              )
            else
              const ChainSmokerLogo(height: 120),
            const SizedBox(height: 20),
            if (_smokerDisplayName != null && !wifiScanPhase)
              Text(
                _smokerDisplayName!,
                style: const TextStyle(
                  color: OnboardingTheme.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (wifiScanPhase && _wifiScanBusy)
              Text(
                'Scanning Wi-Fi...',
                style: OnboardingTheme.subtitleStyle.copyWith(
                  color: OnboardingTheme.text,
                ),
              ),
            const Spacer(),
          ] else if (controllers.isEmpty) ...[
            const Spacer(),
            Icon(
              _lanWifiDiscoveryEnabled && _wifiDiscovery.scanning.value
                  ? Icons.wifi_find
                  : Icons.bluetooth_searching,
              color: OnboardingTheme.muted,
              size: 72,
            ),
            const SizedBox(height: 16),
            Text(
              _showingInitialScan
                  ? 'Scanning for controllers...'
                  : 'No controller found yet.',
              style: OnboardingTheme.subtitleStyle,
              textAlign: TextAlign.center,
            ),
            if (_lanWifiDiscoveryEnabled &&
                !_showingInitialScan &&
                !_wifiDiscovery.scanning.value) ...[
              const SizedBox(height: 10),
              Text(
                'If the controller is on your Wi-Fi, check iOS Settings -> Chain Smoker -> '
                'Local Network is on, then tap Scan again below.',
                textAlign: TextAlign.center,
                style: OnboardingTheme.subtitleStyle.copyWith(fontSize: 13),
              ),
            ],
            if (!_showingInitialScan) ...[
              const SizedBox(height: 24),
              OnboardingPillButton(
                label: 'Scan again',
                accent: true,
                enabled: !_busy && !_connecting,
                onPressed: _loadDeviceList,
              ),
            ],
            const Spacer(),
          ] else ...[
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 12),
                children: [
                  if (_connecting && !_paired) _bleConnectWaitBanner(),
                  _sectionHeader('BLUETOOTH'),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 20),
                    decoration: BoxDecoration(
                      color: OnboardingTheme.card,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < controllers.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, color: OnboardingTheme.cardBorder),
                          Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: _connecting
                                ? null
                                : (_) => _tapAdvert(controllers[i]),
                            child: Semantics(
                              button: true,
                              label: AutomationSemantics.onboardingBlePick,
                              child: ListTile(
                              key: ValueKey(controllers[i].device.remoteId.str),
                              leading: const Icon(
                                Icons.local_fire_department_outlined,
                                color: OnboardingTheme.text,
                              ),
                              title: Text(
                                controllers[i].name,
                                style: const TextStyle(color: OnboardingTheme.text),
                              ),
                              trailing: _connectingBleId ==
                                      controllers[i].device.remoteId.str
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: OnboardingTheme.accent,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.chevron_right,
                                      color: OnboardingTheme.muted,
                                    ),
                              onTap: _connecting
                                  ? null
                                  : () => _tapAdvert(controllers[i]),
                            ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (widget.mode == BleSetupMode.addController &&
              !_paired &&
              _pairCode == null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: OnboardingPillButton(
                label: 'Scan a QR code',
                accent: true,
                enabled: !_busy && !_connecting,
                onPressed: _scanJoinQr,
              ),
            ),
          ],
          if (_statusTone == _SetupStatusTone.busy &&
              _connecting &&
              !_paired &&
              !_wifiSheetOpen) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: OnboardingTheme.subtitleStyle.copyWith(
                  color: OnboardingTheme.text,
                  fontSize: 13,
                ),
              ),
            ),
          ],
          if (_statusTone == _SetupStatusTone.error && !_wifiSheetOpen) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: OnboardingTheme.error, fontSize: 13),
              ),
            ),
            if (pairingFailed) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: OnboardingPillButton(
                  label: 'Scan',
                  accent: true,
                  enabled: !_busy && !_connecting,
                  onPressed: _loadDeviceList,
                ),
              ),
            ],
            if (wifiScanPhase && !_wifiScanBusy && !_wifiJoinInProgress) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: OnboardingPillButton(
                  label: 'Retry',
                  accent: true,
                  enabled: !_busy && !_connecting,
                  onPressed: _retrySmokerWifiScan,
                ),
              ),
            ],
          ],
        ],
      ),
      ),
    );
  }

  Widget _bleConnectWaitBanner() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: OnboardingTheme.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: OnboardingTheme.cardBorder),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: OnboardingTheme.accent,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Please wait',
                    style: TextStyle(
                      color: OnboardingTheme.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _status,
                    style: OnboardingTheme.subtitleStyle.copyWith(fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Stay next to the controller. This can take up to 20 seconds.',
                    style: OnboardingTheme.subtitleStyle.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _sectionHeader(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(36, 0, 20, 8),
      child: Text(
        text,
        style: const TextStyle(color: OnboardingTheme.muted, fontSize: 13),
      ),
    );

class _SmokerNameResult {
  const _SmokerNameResult({
    required this.displayLabel,
    required this.displayHost,
  });

  final String displayLabel;
  final String displayHost;
}

/// After BLE Allow, before Wi-Fi scan.
class _SmokerNamePage extends StatefulWidget {
  const _SmokerNamePage({
    required this.bleAdvertName,
    required this.ble,
    this.redo = false,
    this.prefillFromActiveSlot = true,
  });

  final String bleAdvertName;
  final BleProvisionClient ble;

  /// Panel Back returned here. Do not send the saved name again by itself.
  final bool redo;

  /// False when adding another controller (do not reuse the active unit's name).
  final bool prefillFromActiveSlot;

  @override
  State<_SmokerNamePage> createState() => _SmokerNamePageState();
}

class _SmokerNamePageState extends State<_SmokerNamePage> {
  static const _suggestions = [
    'Back Yard',
    'Back Deck',
    'Front Deck',
    'Garage',
    'Custom',
  ];

  late final TextEditingController _label;
  String? _error;
  late final String? _deviceHost;
  String _picked = 'Custom';
  var _sending = false;
  void Function(String step)? _prevStep;

  @override
  void initState() {
    super.initState();
    _deviceHost = Cs1PotBle.lanHostFromAdvert(widget.bleAdvertName);
    _label = TextEditingController();
    _prevStep = widget.ble.onControllerStep;
    widget.ble.onControllerStep = (step) {
      _prevStep?.call(step);
      if (!mounted || _sending) return;
      if (step == 'Confirm code' || step == PanelSetupStep.ready) {
        Navigator.of(context).pop();
      }
    };
    unawaited(_boot());
  }

  Future<void> _boot() async {
    try {
      await widget.ble.syncGrillCanonicalIdentity(widget.bleAdvertName);
      await widget.ble.acknowledgeStep(PanelSetupStep.waitingForName);
    } catch (_) {}
    if (widget.prefillFromActiveSlot) {
      final saved = await AppSetupStore.loadSmokerDisplayName();
      if (!mounted) return;
      if (saved != null && saved.isNotEmpty) {
        if (_suggestions.contains(saved)) {
          _picked = saved;
        } else {
          _picked = 'Custom';
          _label.text = saved;
        }
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.ble.onControllerStep = _prevStep;
    _label.dispose();
    super.dispose();
  }

  void _selectSuggestion(String name) {
    setState(() {
      _picked = name;
      _error = null;
      if (name != 'Custom') {
        _label.clear();
      }
    });
  }

  bool get _canContinue {
    if (_sending) return false;
    final label = _picked == 'Custom' ? _label.text.trim() : _picked;
    return label.length >= 4 && (_deviceHost?.isNotEmpty ?? false);
  }

  Future<void> _continue() async {
    final host = _deviceHost;
    if (host == null || host.isEmpty) {
      setState(() {
        _error = 'Could not read this unit\'s LAN address from Bluetooth.';
      });
      return;
    }
    final label = _picked == 'Custom' ? _label.text.trim() : _picked;
    if (label.length < 4) {
      setState(() {
        _error = 'Minimum 4 characters required';
      });
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.ble.syncGrillCanonicalIdentity(widget.bleAdvertName);
      await widget.ble.sendCfg('SMOKER_NAME', label);
      final stepOk = await widget.ble.acknowledgeStep(
        PanelSetupStep.onlineAccount,
        timeout: const Duration(seconds: 12),
      );
      if (!stepOk) {
        throw StateError(
          'The controller did not confirm your name. Stay on Bluetooth and tap Continue again.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is StateError
            ? e.message
            : 'Could not send the name to the controller. Stay near it and try again.';
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      _SmokerNameResult(displayLabel: label, displayHost: host),
    );
  }

  @override
  Widget build(BuildContext context) {
    final custom = _picked == 'Custom';
    return OnboardingScaffold(
      title: 'Name your device',
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: OnboardingPillButton(
          label: 'Continue',
          accent: true,
          enabled: _canContinue,
          semanticsLabel: AutomationSemantics.onboardingNameContinue,
          onPressed: _canContinue ? () => unawaited(_continue()) : null,
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (custom)
              TextField(
                controller: _label,
                autofocus: true,
                autocorrect: false,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
                decoration: OnboardingTheme.fieldDecoration(hint: 'Enter Name'),
                onChanged: (_) => setState(() => _error = null),
              ),
            if (custom && (_error != null || _label.text.trim().length < 4)) ...[
              const SizedBox(height: 8),
              Text(
                _error ?? 'Minimum 4 characters required',
                style: TextStyle(
                  color: _error != null ? OnboardingTheme.error : OnboardingTheme.error,
                  fontSize: 13,
                ),
              ),
            ],
            const SizedBox(height: 20),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Suggested', style: OnboardingTheme.subtitleStyle),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final s in _suggestions)
                  OnboardingSuggestionChip(
                    label: s,
                    selected: _picked == s,
                    onTap: () {
                      if (_sending) return;
                      _selectSuggestion(s);
                    },
                  ),
              ],
            ),
            if (_sending) ...[
              const SizedBox(height: 28),
              const Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: OnboardingTheme.accent,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Sending to controller...',
                textAlign: TextAlign.center,
                style: OnboardingTheme.subtitleStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Full-screen Wi-Fi pick. A modal sheet was eating every tap on iOS.
class _WifiProvisionPage extends StatefulWidget {
  const _WifiProvisionPage({
    required this.smokerName,
    required this.networks,
    required this.selectedSsid,
    required this.ssidController,
    required this.passController,
    required this.onRescan,
  });

  final String smokerName;
  final List<String> networks;
  final String? selectedSsid;
  final TextEditingController ssidController;
  final TextEditingController passController;
  final Future<List<String>> Function() onRescan;

  @override
  State<_WifiProvisionPage> createState() => _WifiProvisionPageState();
}

class _WifiProvisionPageState extends State<_WifiProvisionPage> {
  late List<String> _networks;
  String? _selected;
  bool _scanning = false;
  String? _error;
  bool _manualAutoOpened = false;

  @override
  void initState() {
    super.initState();
    _networks = List<String>.from(widget.networks);
    _selected = widget.selectedSsid;
    widget.ssidController.addListener(_rebuild);
    widget.passController.addListener(_rebuild);
    if (_networks.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_openManualIfEmpty());
      });
    }
  }

  Future<void> _openManualIfEmpty() async {
    if (!mounted || _manualAutoOpened || _networks.isNotEmpty) return;
    _manualAutoOpened = true;
    await _openManual();
  }

  @override
  void dispose() {
    widget.ssidController.removeListener(_rebuild);
    widget.passController.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _pick(String ssid) async {
    setState(() {
      _selected = ssid;
      _error = null;
    });
    widget.ssidController.text = ssid;
    final stored = await AppSetupStore.loadWifiPassForSsid(ssid);
    if (!mounted) return;
    if (stored != null && stored.isNotEmpty) {
      widget.passController.text = stored;
    }
    setState(() {});
    final sent = await Navigator.of(context).push<bool>(
      onboardingPageRoute<bool>(
        _WifiPasswordPage(
          ssid: ssid,
          passController: widget.passController,
        ),
      ),
    );
    if (!mounted) return;
    if (sent == true) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _rescan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final nets = await widget.onRescan();
      if (!mounted) return;
      setState(() {
        _networks = nets;
        if (nets.isNotEmpty) {
          _selected = nets.first;
          widget.ssidController.text = nets.first;
        } else {
          _selected = null;
          widget.ssidController.clear();
        }
      });
      if (_selected != null) {
        await _pick(_selected!);
      } else if (_networks.isEmpty) {
        await _openManualIfEmpty();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _openManual() async {
    widget.ssidController.clear();
    final sent = await Navigator.of(context).push<bool>(
      onboardingPageRoute<bool>(
        _WifiPasswordPage(
          ssid: '',
          passController: widget.passController,
          ssidController: widget.ssidController,
          manualSsid: true,
        ),
      ),
    );
    if (!mounted) return;
    if (sent == true) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showManual = _networks.isEmpty;
    return OnboardingScaffold(
      trailing: TextButton(
        onPressed: _scanning ? null : () => unawaited(_rescan()),
        child: Text(
          _scanning ? '...' : 'Rescan',
          style: OnboardingTheme.linkStyle,
        ),
      ),
      title: 'Choose your Wi-Fi network',
      subtitle:
          'Give the controller access to your 2.4 GHz network for home control.',
      body: Column(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: OnboardingTheme.error, fontSize: 13),
              ),
            ),
          const SizedBox(height: 12),
          if (showManual)
            Expanded(
              child: Center(
                child: Text(
                  'No networks found near the controller.',
                  style: OnboardingTheme.subtitleStyle,
                ),
              ),
            )
          else
            Expanded(
              child: OnboardingNetworkList(
                items: _networks,
                selected: _selected,
                onTap: (ssid) => unawaited(_pick(ssid)),
              ),
            ),
        ],
      ),
    );
  }
}

class _WifiPasswordPage extends StatefulWidget {
  const _WifiPasswordPage({
    required this.ssid,
    required this.passController,
    this.ssidController,
    this.manualSsid = false,
  });

  final String ssid;
  final TextEditingController passController;
  final TextEditingController? ssidController;
  final bool manualSsid;

  @override
  State<_WifiPasswordPage> createState() => _WifiPasswordPageState();
}

class _WifiPasswordPageState extends State<_WifiPasswordPage> {
  bool get _ready {
    final name = widget.manualSsid
        ? (widget.ssidController?.text.trim() ?? '')
        : widget.ssid.trim();
    return name.isNotEmpty && widget.passController.text.length >= _kMinWifiPassLen;
  }

  @override
  void initState() {
    super.initState();
    widget.passController.addListener(_onPassChanged);
    widget.ssidController?.addListener(_onPassChanged);
  }

  void _onPassChanged() {
    if (mounted) setState(() {});
  }

  void _continue() {
    if (!_ready) return;
    Navigator.of(context).pop(true);
  }

  @override
  void dispose() {
    widget.passController.removeListener(_onPassChanged);
    widget.ssidController?.removeListener(_onPassChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final network = widget.manualSsid
        ? (widget.ssidController?.text.trim() ?? '')
        : widget.ssid;
    return OnboardingScaffold(
      resizeForKeyboard: true,
      trailing: TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel', style: OnboardingTheme.linkStyle),
      ),
      title: 'Enter Password',
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: OnboardingPillButton(
          label: 'Continue',
          accent: true,
          enabled: _ready,
          semanticsLabel: AutomationSemantics.onboardingWifiSend,
          onPressed: _ready ? _continue : null,
        ),
      ),
      subtitle: widget.manualSsid
          ? 'Enter your 2.4 GHz network name and password.'
          : 'Enter password of the Wi-Fi',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
        child: Column(
          children: [
            if (widget.manualSsid && widget.ssidController != null) ...[
              TextField(
                controller: widget.ssidController,
                autocorrect: false,
                style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
                decoration: OnboardingTheme.fieldDecoration(hint: 'Network name'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
            ],
            TextField(
              controller: widget.passController,
              obscureText: false,
              autocorrect: false,
              enableSuggestions: false,
              autofocus: !widget.manualSsid,
              style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
              decoration: OnboardingTheme.fieldDecoration(hint: 'Password'),
              onChanged: (_) => setState(() {}),
            ),
            if (network.isNotEmpty && !widget.manualSsid) ...[
              const SizedBox(height: 10),
              Text(
                network,
                textAlign: TextAlign.center,
                style: OnboardingTheme.subtitleStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
