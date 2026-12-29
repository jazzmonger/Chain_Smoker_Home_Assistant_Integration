import 'dart:async';

import 'package:flutter/material.dart';

import '../all_temps_palette.dart';
import '../all_temps_probe_identity.dart';
import '../all_temps_probe_labels.dart';
import '../all_temps_series_catalog.dart';
import '../all_temps_time_windows.dart';
import '../all_temps_vps_sync.dart';
import '../app_setup_store.dart';
import '../controller_registry.dart';
import '../cook_theme.dart';
import '../demo/demo_cook.dart' show DemoCook;
import '../models/device_state.dart';
import '../cook_alert.dart';
import '../esphome_link.dart';
import '../notification_choices.dart';
import '../phone_alerts.dart';
import '../push_notify.dart';
import '../setpoint_history.dart';
import '../temp_history.dart';
import '../temp_units.dart';
import '../temps_series_look.dart';
import '../widgets/active_controller_plate.dart';
import '../widgets/all_temps_multi_graph.dart';
import '../widgets/all_temps_series_chip.dart';
import '../widgets/all_temps_series_menu.dart';
import '../widgets/temps_list_view.dart';
import '../widgets/temps_probe_carousel.dart';
import '../widgets/temps_series_edit_dialog.dart';

/// Temps tab — All Temps multi-series graph with ordered series and VPS backfill.
enum _TempsView { all, cook, meats, fire }

class TempsTabScreen extends StatefulWidget {
  const TempsTabScreen({
    super.key,
    required this.link,
    required this.demo,
    required this.vpsSync,
    this.visible = true,
    this.listView = false,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final AllTempsVpsSync vpsSync;

  /// False when another tab or the firmware page is showing.
  final bool visible;

  /// Reading list instead of the graph.
  final bool listView;

  @override
  State<TempsTabScreen> createState() => _TempsTabScreenState();
}

class _TempsTabScreenState extends State<TempsTabScreen>
    with WidgetsBindingObserver {
  /// Match VPS session sample cap; default 1800 evicted merged backfill under live MQTT.
  final TempHistory _chamber = TempHistory(maxSamples: 12000);
  final TempHistory _firepot = TempHistory(maxSamples: 12000);
  final TempHistory _setHist = TempHistory(maxSamples: 12000);
  final Map<String, TempHistory> _localHist = {};
  int _windowPreset = 3;
  bool _demoFullSpan = false;
  final _view = _TempsView.all;
  final Set<String> _enabled = Set<String>.from(allTempsDefaultPalette);
  final Set<String> _palette = Set<String>.from(allTempsDefaultPalette);
  /// Cloud probes the user removed from the + menu. A portal refresh must
  /// not put those back on the graph.
  final Set<String> _cloudDismissed = {};

  /// Cloud probes already offered on this controller. A later portal list
  /// does not check them again.
  final Set<String> _knownCloud = {};
  bool _seriesPrefsReady = false;
  bool _paletteTouched = false;
  bool _hadSavedPalette = false;
  bool _haPortalSignedIn = false;
  bool _vpsRefreshing = false;
  bool _demoCookShown = false;
  bool _vpsCoreHistoryRefreshDone = false;
  bool _seriesMenuOpen = false;
  String? _seriesPrefsDeviceId;
  Map<String, String> _probeNames = {};
  Map<String, String> _seriesColors = {};
  Map<String, TempsSeriesAlert> _alertF = {};
  final Map<String, int> _cloudArm = {};

  /// Probes whose Alert-at switch is on in the controller (HA panel).
  Set<String> _ctrlAlertOn = {};

  /// Series that already reached the alert and have not dropped back below it.
  final Set<String> _alertLatched = {};

  /// The reading has been below the target since this alert was armed.
  /// A probe that is already past the target when the switch turns on does
  /// not count as reaching it.
  final Set<String> _alertSeenBelow = {};
  final List<DateTime> _localDoorOpens = [];
  bool? _doorWasOn;

  // Same built-in colors as the controller panel.
  static const _chamberColor = Color(0xFFEAB308);
  static const _firepotColor = Color(0xFFF97316);
  static const _setColor = Color(0xFFFAFAFA);
  static const _probeColors = [
    Color(0xFF22D3EE),
    Color(0xFF3B82F6),
    Color(0xFFA78BFA),
    Color(0xFFA1A1AA),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.demo.running) {
      _armDemoCook();
      _demoCookShown = true;
    }
    widget.link.state.addListener(_onLive);
    widget.link.tempsLookTick.addListener(_onControllerTempsLook);
    widget.demo.addListener(_onDemo);
    _seriesPrefsDeviceId = ControllerRegistry.instance.activeDeviceId?.trim();
    ControllerRegistry.instance.addListener(_onActiveControllerChanged);
    unawaited(_loadSeriesPrefs().then((_) {
      if (!mounted) return;
      if (widget.demo.running) {
        setState(_armDemoCook);
        return;
      }
      final catalog = buildAllTempsSeriesCatalog(
        widget.link.state.value,
        vpsCloudProbes: widget.vpsSync.cloudProbes,
      );
      _reconcileSeriesKeysWithCatalog(catalog);
    }));
    _onLive();
    widget.vpsSync.addListener(_onVpsUpdated);
    widget.vpsSync.attachChamberHistory(_chamber);
    widget.vpsSync.attachSetpointHistory(_setHist);
    widget.vpsSync.attachFirepotHistory(_firepot);
    unawaited(_loadHaPortalSignedIn());
  }

  Future<void> _loadHaPortalSignedIn() async {
    if (!widget.link.capabilities.embedded) return;
    final signedIn = await widget.link.portalSignedIn();
    if (!mounted || signedIn == _haPortalSignedIn) return;
    setState(() => _haPortalSignedIn = signedIn);
  }

  @override
  void didUpdateWidget(covariant TempsTabScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.demo.running && !_demoCookShown) {
      _armDemoCook();
      _demoCookShown = true;
    } else if (!widget.demo.running && _demoCookShown) {
      _disarmDemoCook();
      _demoCookShown = false;
    }
    if (!widget.visible && _seriesMenuOpen) {
      _seriesMenuOpen = false;
    }
    if (_seriesMenuOpen &&
        (widget.link.firmwareUpdateActive.value ||
            widget.link.firmwareScreenOpen.value)) {
      _seriesMenuOpen = false;
    }
  }

  void _armDemoCook() {
    _demoFullSpan = true;
    _windowPreset = AllTempsTimeWindows.durations.length - 1;
    for (final key in [
      ...DemoCook.probeHistoryKeys,
      ...DemoCook.cloudProbeHistoryKeys,
    ]) {
      _palette.add(key);
      _enabled.add(key);
    }
  }

  void _disarmDemoCook() {
    for (final key in [
      ...DemoCook.probeHistoryKeys,
      ...DemoCook.cloudProbeHistoryKeys,
    ]) {
      _palette.remove(key);
      _enabled.remove(key);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.vpsSync.removeListener(_onVpsUpdated);
    widget.vpsSync.detachChamberHistory(_chamber);
    widget.vpsSync.detachSetpointHistory(_setHist);
    widget.vpsSync.detachFirepotHistory(_firepot);
    for (final entry in _localHist.entries) {
      widget.vpsSync.detachLocalProbeHistory(entry.key, entry.value);
    }
    ControllerRegistry.instance.removeListener(_onActiveControllerChanged);
    widget.link.tempsLookTick.removeListener(_onControllerTempsLook);
    widget.link.state.removeListener(_onLive);
    widget.demo.removeListener(_onDemo);
    super.dispose();
  }

  void _onActiveControllerChanged() {
    final id = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    if (id.isEmpty || id == _seriesPrefsDeviceId) return;
    unawaited(_switchTempsController(id));
  }

  Future<void> _switchTempsController(String newId) async {
    if (widget.demo.running) return;
    final oldId = _seriesPrefsDeviceId?.trim() ?? '';
    if (oldId.isNotEmpty && oldId != newId) {
      await AppSetupStore.saveAllTempsEnabledSeriesForDevice(oldId, _enabled);
      await AppSetupStore.saveAllTempsPaletteForDevice(oldId, _palette);
      await AppSetupStore.saveAllTempsKnownCloudForDevice(oldId, _knownCloud);
      await AppSetupStore.saveInternalProbeNames(oldId, _probeNames);
      await AppSetupStore.saveTempsSeriesColors(oldId, _seriesColors);
      await AppSetupStore.saveTempsAlerts(oldId, _alertF);
    }
    _seriesPrefsReady = false;
    _paletteTouched = false;
    _hadSavedPalette = false;
    _cloudDismissed.clear();
    _knownCloud.clear();
    _chamber.clear();
    _firepot.clear();
    _setHist.clear();
    _localDoorOpens.clear();
    _doorWasOn = null;
    for (final entry in _localHist.entries) {
      widget.vpsSync.detachLocalProbeHistory(entry.key, entry.value);
      entry.value.clear();
    }
    _localHist.clear();
    _vpsCoreHistoryRefreshDone = false;
    _seriesPrefsDeviceId = newId;
    await _loadSeriesPrefs();
    if (!mounted) return;
    final catalog = buildAllTempsSeriesCatalog(
      widget.link.state.value,
      vpsCloudProbes: widget.vpsSync.cloudProbes,
    );
    _reconcileSeriesKeysWithCatalog(catalog);
    unawaited(_refreshFromVps());
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_persistSeriesPrefs());
    }
    if (state == AppLifecycleState.resumed &&
        !widget.demo.running &&
        widget.link.capabilities.probeFeed) {
      unawaited(widget.vpsSync.refreshNow());
    }
  }

  /// Chamber and fire come from LAN/BLE `cst/live` when the cook link is live.
  bool get _localCoreTempsLive =>
      !widget.demo.running && widget.link.state.value.grillDataLive;

  void _onVpsUpdated() {
    if (!widget.demo.running) {
      final s = widget.link.state.value;
      // VPS `chamber_points` / `firepot_points` merge in [AllTempsVpsSync._fetch].
      // Live scalars stay on LAN/BLE; only push VPS snapshot when the cook link is down.
      if (!_localCoreTempsLive && s.chamberF == null && widget.vpsSync.chamberF != null) {
        _chamber.push(widget.vpsSync.chamberF);
      }
      if (s.chamberF == null && isValidCookSetpointF(widget.vpsSync.setpointF)) {
        _setHist.push(widget.vpsSync.setpointF);
      }
      if (!_localCoreTempsLive &&
          s.firepotF == null &&
          widget.vpsSync.firepotF != null) {
        _firepot.push(widget.vpsSync.firepotF);
      }
      final catalog = buildAllTempsSeriesCatalog(
        s,
        vpsCloudProbes: widget.vpsSync.cloudProbes,
      );
      for (final e in catalog) {
        if (e.kind != AllTempsSeriesKind.cloudProbe) continue;
        final key = historyKeyForCatalogEntry(e);
        final live = e.live;
        if (live?.tempF == null || live!.thermoworksStale) continue;
        _historyForKey(key, false).push(live.tempF);
      }
    }
    if (!widget.demo.running && widget.vpsSync.cloudProbes.isNotEmpty) {
      final s = widget.link.state.value;
      final catalog = buildAllTempsSeriesCatalog(
        s,
        vpsCloudProbes: widget.vpsSync.cloudProbes,
      );
      _reconcileSeriesKeysWithCatalog(catalog);
      _adoptPortalProbes(catalog);
    }
    if (mounted) setState(() {});
  }

  /// A cloud probe the phone has not offered yet joins the graph once.
  /// One the user already left unchecked stays unchecked.
  void _adoptPortalProbes(List<AllTempsSeriesCatalogEntry> catalog) {
    if (!_seriesPrefsReady || widget.demo.running) return;
    final clouds = <String>[
      for (final e in catalog)
        if (e.kind == AllTempsSeriesKind.cloudProbe)
          historyKeyForCatalogEntry(e),
    ];
    final plan = planCloudProbeAdoption(
      palette: _palette,
      known: _knownCloud,
      dismissed: _cloudDismissed,
      catalogCloudKeys: clouds,
      hadSavedPalette: _hadSavedPalette,
    );
    final knownChanged = plan.known.length != _knownCloud.length ||
        !plan.known.containsAll(_knownCloud);
    if (plan.add.isEmpty && !knownChanged) return;
    setState(() {
      _knownCloud
        ..clear()
        ..addAll(plan.known);
      var palette = Set<String>.from(_palette);
      var enabled = Set<String>.from(_enabled);
      for (final key in plan.add) {
        palette = AllTempsProbeIdentity.withPaletteKey(
          palette,
          key,
          included: true,
        );
        enabled = AllTempsProbeIdentity.withPaletteKey(
          enabled,
          key,
          included: true,
        );
      }
      _replaceKeySet(_palette, palette);
      _replaceKeySet(_enabled, enabled);
    });
    unawaited(_persistSeriesPrefs());
  }

  void _rememberCloudChoice(String id, bool included) {
    final norm = AllTempsProbeIdentity.normalizeHistoryKey(id);
    if (norm == null || !norm.startsWith('cloud:')) return;
    _knownCloud.add(norm);
    if (included) {
      _cloudDismissed.remove(norm);
    } else {
      _cloudDismissed.add(norm);
    }
  }

  Future<void> _loadSeriesPrefs() async {
    _seriesPrefsReady = false;
    final deviceId =
        _seriesPrefsDeviceId ?? ControllerRegistry.instance.activeDeviceId ?? '';
    final enabledRaw =
        await AppSetupStore.loadAllTempsEnabledSeriesForDevice(deviceId);
    final paletteRaw = await AppSetupStore.loadAllTempsPaletteForDevice(deviceId);
    final knownRaw =
        await AppSetupStore.loadAllTempsKnownCloudForDevice(deviceId);
    final names = await AppSetupStore.loadInternalProbeNames(deviceId);
    final colors = await AppSetupStore.loadTempsSeriesColors(deviceId);
    final alerts = await AppSetupStore.loadTempsAlerts(deviceId);
    final dropCore = alerts.keys.any((key) => !_alertAllowed(key));
    final keepEdits = _paletteTouched;
    setState(() {
      if (!keepEdits) {
        var nextPalette = Set<String>.from(allTempsDefaultPalette);
        var nextEnabled = Set<String>.from(allTempsDefaultPalette);

        if (paletteRaw.isNotEmpty) {
          nextPalette = paletteRaw.toSet();
        } else if (enabledRaw.isNotEmpty) {
          nextPalette = {...enabledRaw, ...allTempsDefaultPalette};
        }

        if (enabledRaw.isNotEmpty) {
          nextEnabled = enabledRaw.toSet();
        }

        _palette
          ..clear()
          ..addAll(
            AllTempsProbeIdentity.normalizeHistoryKeySet(nextPalette),
          );
        _enabled
          ..clear()
          ..addAll(
            AllTempsProbeIdentity.normalizeHistoryKeySet(nextEnabled),
          );
        _enabled.removeWhere((k) => !_onPalette(k));
      }
      _knownCloud
        ..clear()
        ..addAll(AllTempsProbeIdentity.normalizeHistoryKeySet(knownRaw));
      for (final key in _palette) {
        if (key.startsWith('cloud:')) _knownCloud.add(key);
      }
      _cloudDismissed
        ..clear()
        ..addAll(_knownCloud.where((k) => !_onPalette(k)));
      _hadSavedPalette = paletteRaw.isNotEmpty;
      _probeNames = names;
      _seriesColors = colors;
      _alertF = alerts;
      _alertF.removeWhere((key, _) => !_alertAllowed(key));
      _alertLatched.clear();
    });
    _seriesPrefsReady = true;
    if (keepEdits) unawaited(_persistSeriesPrefs());
    if (dropCore) {
      await AppSetupStore.saveTempsAlerts(deviceId, _alertF);
    }
    _applyControllerTempsLook();
    unawaited(_pushProbeAlerts());
  }

  /// Saved Alert-at switches live on the phone. Push the on/off bit so the
  /// panel bell matches without another Save.
  Future<void> _pushProbeAlerts() async {
    if (widget.demo.running) return;
    for (final entry in _alertF.entries) {
      final slot = _controllerSlot(entry.key);
      if (slot == null || !slot.startsWith('p')) continue;
      try {
        await widget.link.applyTempsLook(
          slot: slot,
          alertOn: entry.value.on,
          alertF: entry.value.fahrenheit,
        );
      } catch (_) {}
    }
  }

  void _reconcileSeriesKeysWithCatalog(List<AllTempsSeriesCatalogEntry> catalog) {
    // Remap probe ids only. Do not force-add catalog keys -- the + menu lists
    // every sensor, and unchecked ones stay off the pills until the user adds them.
    final nextPalette = reconcileAllTempsSeriesKeys(_palette, catalog);
    final nextEnabled = reconcileAllTempsSeriesKeys(_enabled, catalog)
      ..removeWhere((k) => !nextPalette.contains(k));
    if (nextPalette.length == _palette.length &&
        nextPalette.containsAll(_palette) &&
        nextEnabled.length == _enabled.length &&
        nextEnabled.containsAll(_enabled)) {
      return;
    }
    setState(() {
      _palette
        ..clear()
        ..addAll(nextPalette);
      _enabled
        ..clear()
        ..addAll(nextEnabled);
    });
    if (_seriesPrefsReady) unawaited(_persistSeriesPrefs());
  }

  bool get _haEmbedded => widget.link.capabilities.embedded;

  bool get _showPortalRefresh =>
      !_haEmbedded || _haPortalSignedIn;

  Future<void> _refreshFromVps({bool userInitiated = false}) async {
    if (!widget.link.capabilities.probeFeed) return;
    if (_vpsRefreshing || widget.demo.running) return;
    if (_haEmbedded && !_haPortalSignedIn) {
      await _loadHaPortalSignedIn();
      if (!mounted) return;
      if (!_haPortalSignedIn) {
        // Local probes already come from Home Assistant. A signed-out portal
        // is not a Settings sign-in problem on this panel.
        return;
      }
    }
    setState(() => _vpsRefreshing = true);
    var ok = false;
    try {
      ok = await widget.vpsSync.refreshNow(forceRefresh: true);
    } finally {
      if (mounted) setState(() => _vpsRefreshing = false);
    }
    if (!mounted) return;
    if (!ok) {
      if (_haEmbedded && !userInitiated) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _haEmbedded
                ? 'Could not refresh probes from Home Assistant.'
                : 'Could not refresh from the online portal. Sign in under Settings and check the active controller.',
          ),
        ),
      );
    } else {
      final s = widget.link.state.value;
      final catalog = buildAllTempsSeriesCatalog(
        s,
        vpsCloudProbes: widget.vpsSync.cloudProbes,
      );
      _reconcileSeriesKeysWithCatalog(catalog);
      unawaited(_persistSeriesPrefs());
    }
  }

  Future<void> _persistSeriesPrefs() async {
    if (!_seriesPrefsReady) return;
    final deviceId =
        _seriesPrefsDeviceId ?? ControllerRegistry.instance.activeDeviceId ?? '';
    await AppSetupStore.saveAllTempsEnabledSeriesForDevice(deviceId, _enabled);
    await AppSetupStore.saveAllTempsPaletteForDevice(deviceId, _palette);
    await AppSetupStore.saveAllTempsKnownCloudForDevice(deviceId, _knownCloud);
  }

  void _onDemo() {
    if (!mounted) return;
    final running = widget.demo.running;
    setState(() {
      // Demo notifies every second. Only the on/off edge may add or remove
      // series. Re-arming here forced Meat and the other probes back on.
      if (running && !_demoCookShown) {
        _armDemoCook();
        _demoCookShown = true;
      } else if (!running && _demoCookShown) {
        _disarmDemoCook();
        _demoCookShown = false;
      }
    });
    _checkTempAlerts();
  }

  TempHistory _historyForKey(String key, bool demoOn) {
    if (key == 'chamber') {
      return demoOn ? widget.demo.chamberHist : _chamber;
    }
    if (key == 'firepot') {
      return demoOn ? widget.demo.firepotHist : _firepot;
    }
    if (key == 'set') {
      return demoOn ? widget.demo.setpointHist : _setHist;
    }
    if (key.startsWith('local:')) {
      if (demoOn) return widget.demo.probeHistFor(key);
      return _localHist.putIfAbsent(key, () {
        final hist = TempHistory(maxSamples: 12000);
        widget.vpsSync.attachLocalProbeHistory(key, hist);
        return hist;
      });
    }
    if (key.startsWith('cloud:')) {
      if (demoOn) return widget.demo.probeHistFor(key);
      return widget.vpsSync.historyFor(key);
    }
    return TempHistory();
  }

  void _pushLiveSamples(List<AllTempsSeriesCatalogEntry> catalog, bool demoOn) {
    if (demoOn) return;
    final s = widget.link.state.value;
    _chamber.push(s.chamberF);
    _firepot.push(s.firepotF);
    _setHist.push(
      liveSetpointSampleF(
        grillDataLive: s.grillDataLive,
        live: widget.link.latestLive,
        fallbackF: s.setpointF,
      ),
    );
    for (final e in catalog) {
      if (e.kind != AllTempsSeriesKind.localProbe &&
          e.kind != AllTempsSeriesKind.cloudProbe) {
        continue;
      }
      final live = e.live;
      if (live?.tempF == null || live!.thermoworksStale) continue;
      final key = historyKeyForCatalogEntry(e);
      final hist = _historyForKey(key, false);
      final t = live.tempF!;
      if (e.kind == AllTempsSeriesKind.cloudProbe &&
          hist.lastF != null &&
          (t - hist.lastF!).abs() < 0.25) {
        continue;
      }
      hist.push(t);
    }
  }

  double? _cloudLiveFromIntegrations(String historyKey) {
    final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(historyKey);
    if (canon == null) return null;
    final cloud = widget.link.state.value.probesCloud;
    for (final p in [
      ...cloud.thermoworksProbes,
      ...cloud.meaterProbes,
      ...cloud.fireboardProbes,
    ]) {
      if (AllTempsProbeIdentity.canonicalProbeId(p.id) == canon) {
        if (p.thermoworksStale) return null;
        return p.tempF;
      }
    }
    for (final p in widget.vpsSync.cloudProbes) {
      if (AllTempsProbeIdentity.canonicalProbeId(p.id) == canon) {
        if (p.thermoworksStale) return null;
        return p.tempF;
      }
    }
    return null;
  }

  void _noteDoorOpen(bool on) {
    final was = _doorWasOn;
    _doorWasOn = on;
    if (was == false && on) {
      _localDoorOpens.add(DateTime.now());
    }
  }

  List<DateTime> _doorMarks() {
    final merged = <DateTime>[
      ...widget.vpsSync.doorOpens,
      ..._localDoorOpens,
    ]..sort();
    final out = <DateTime>[];
    for (final t in merged) {
      if (out.isEmpty || t.difference(out.last).inSeconds.abs() > 8) {
        out.add(t);
      }
    }
    return out;
  }

  void _onGrillDataLiveForVpsHistory() {
    if (widget.demo.running || _vpsCoreHistoryRefreshDone) return;
    if (!widget.link.capabilities.probeFeed) return;
    if (!widget.link.state.value.grillDataLive) return;
    unawaited(() async {
      final ok = await widget.vpsSync.refreshNow(forceRefresh: true);
      if (!mounted || !ok) return;
      setState(() => _vpsCoreHistoryRefreshDone = true);
    }());
  }

  void _onLive() {
    _checkTempAlerts();
    if (widget.demo.running) {
      if (mounted) setState(() {});
      return;
    }
    _onGrillDataLiveForVpsHistory();
    _noteDoorOpen(widget.link.state.value.doorMode);
    final catalog = buildAllTempsSeriesCatalog(
      widget.link.state.value,
      vpsCloudProbes: widget.vpsSync.cloudProbes,
    );
    _pushLiveSamples(catalog, false);
    if (mounted) setState(() {});
  }

  /// One notification when a series climbs to its saved temperature.
  /// Turning the alert on while the reading is already there does not notify.
  /// It can fire again after the reading drops 2 F below that temperature.
  void _checkTempAlerts() {
    if (_alertF.isEmpty) return;
    if (!NotificationChoices.instance.allows('temp')) return;
    final s = widget.link.state.value;
    final demoOn = widget.demo.running;
    final catalog = buildAllTempsSeriesCatalog(
      s,
      vpsCloudProbes: widget.vpsSync.cloudProbes,
    );
    final uf = s.unitsFahrenheit;
    for (final entry in _alertF.entries) {
      if (!_alertAllowed(entry.key) || !entry.value.on) continue;
      if (isControllerMeatProbeKey(entry.key) &&
          widget.link.tempsAlertFromController) {
        continue;
      }
      final target = entry.value.fahrenheit;
      final live = _liveTempForPaletteKey(entry.key, demoOn, s, catalog);
      if (live == null || !live.isFinite) continue;
      final below = live + 0.05 < target;
      if (below) {
        _alertSeenBelow.add(entry.key);
        if (live < target - 2 && _alertLatched.remove(entry.key)) {
          _cloudArm[entry.key] = (_cloudArm[entry.key] ?? 1) + 1;
        }
        continue;
      }
      if (!_alertSeenBelow.contains(entry.key)) {
        _alertLatched.add(entry.key);
        continue;
      }
      if (_alertLatched.contains(entry.key)) continue;
      _alertLatched.add(entry.key);
      final label = _alertLabel(entry.key, catalog);
      final arm = _cloudArm[entry.key] ?? 1;
      final alertId = 'temp-${entry.key}-${target.round()}-a$arm';
      unawaited(
        PhoneAlerts.instance.show(
          CookAlert(
            id: alertId,
            kind: 'temp',
            message: '$label reached ${TempUnits.format(target, uf)}',
            source: PhoneAlerts.originLabel(s),
          ),
        ),
      );
      unawaited(
        PushNotify.instance.reportCloudShown(
          deviceId: ControllerRegistry.instance.activeDeviceId ?? '',
          eventId: alertId,
          series: entry.key,
          targetF: target,
        ),
      );
    }
  }

  String _alertLabel(String key, List<AllTempsSeriesCatalogEntry> catalog) {
    for (final entry in catalog) {
      if (historyKeyForCatalogEntry(entry) != key) continue;
      final label = AllTempsProbeLabels.stripRemoteWord(entry.label).trim();
      if (label.isNotEmpty) return label;
    }
    final named = _seriesLabel(key, '');
    return named.isEmpty ? key : named;
  }

  void _replaceKeySet(Set<String> target, Set<String> next) {
    target
      ..clear()
      ..addAll(next);
  }

  void _toggleGraphSeries(String id) {
    _paletteTouched = true;
    _rememberCloudChoice(id, true);
    setState(() {
      // Pill tap only dims/undims the line. The series stays on the palette
      // (and in the menu top section) until removed from the + menu.
      _replaceKeySet(
        _palette,
        AllTempsProbeIdentity.withPaletteKey(_palette, id, included: true),
      );
      final on = AllTempsProbeIdentity.paletteContainsKey(_enabled, id);
      _replaceKeySet(
        _enabled,
        AllTempsProbeIdentity.withPaletteKey(_enabled, id, included: !on),
      );
    });
    unawaited(_persistSeriesPrefs());
  }

  String _menuReading(
    String key,
    bool demoOn,
    DeviceState s,
    List<AllTempsSeriesCatalogEntry> catalog,
  ) {
    final t = _liveTempForPaletteKey(key, demoOn, s, catalog);
    if (t == null || !t.isFinite) return '--';
    return TempUnits.format(t, s.unitsFahrenheit);
  }

  TempsSeriesLook _seriesLook(String key, Color fallback) {
    return parseTempsSeriesLook(_seriesColors[key], fallback);
  }

  Color _seriesColor(String key, Color fallback) => _seriesLook(key, fallback).graph;

  List<Color?> _seriesSlots(String key, Color fallback) {
    if (_alertAllowed(key)) return _seriesLook(key, fallback).slots;
    final color = _seriesColor(key, fallback);
    return [color, color, color];
  }

  static const _tempsLookKeys = [
    'chamber',
    'set',
    'firepot',
    'local:meat1',
    'local:meat2',
    'local:meat3',
    'local:meat4',
  ];

  void _onControllerTempsLook() {
    if (!mounted || widget.demo.running) return;
    if (_applyControllerTempsLook()) setState(() {});
  }

  /// Paint the names and colors the controller is actually storing.
  /// Returns true when the Temps page should redraw.
  bool _applyControllerTempsLook() {
    final link = widget.link;
    var changed = false;
    if (link.capabilities.embedded) {
      final on = <String>{
        for (var i = 0; i < link.tempsAlertsLive.length && i < 4; i++)
          if (link.tempsAlertsLive[i]) 'local:meat${i + 1}',
      };
      if (on.length != _ctrlAlertOn.length || !on.containsAll(_ctrlAlertOn)) {
        _ctrlAlertOn = on;
        changed = true;
      }
    }
    if (!link.tempsLookFromController) return changed;
    final names = link.probeNamesLive;
    for (var i = 0; i < controllerMeatProbeSlots.length && i < names.length; i++) {
      final key = controllerMeatProbeSlots[i].$1;
      final name = sanitizeControllerProbeName(names[i]);
      final had = _probeNames[key];
      if (name == null) {
        if (_probeNames.remove(key) != null) changed = true;
      } else if (had != name) {
        _probeNames[key] = name;
        changed = true;
      }
    }
    final colors = link.tempsColorsLive;
    final bars = link.tempsBarsLive;
    for (var i = 0; i < _tempsLookKeys.length && i < colors.length; i++) {
      final key = _tempsLookKeys[i];
      final hex = colors[i].trim().toUpperCase();
      final bar = i >= 3 && (i - 3) < bars.length ? bars[i - 3].trim().toUpperCase() : '';
      String? encoded;
      if (bar.isNotEmpty) {
        final slots = <Color?>[];
        for (final part in bar.split(',')) {
          slots.add(tempsSeriesColorFromHex(part));
        }
        while (slots.length < 3) {
          slots.add(null);
        }
        final graph = tempsSeriesColorFromHex(hex) ??
            slots.firstWhere((c) => c != null, orElse: () => null) ??
            _probeColors[i - 3];
        encoded = encodeTempsSeriesLook(slots.take(3).toList(), graph);
      } else if (hex.isNotEmpty) {
        encoded = hex;
      }
      if (encoded == null) {
        if (_seriesColors.remove(key) != null) changed = true;
      } else if (_seriesColors[key] != encoded) {
        _seriesColors[key] = encoded;
        changed = true;
      }
    }
    if (changed) {
      final deviceId =
          _seriesPrefsDeviceId ?? ControllerRegistry.instance.activeDeviceId ?? '';
      unawaited(AppSetupStore.saveInternalProbeNames(deviceId, _probeNames));
      unawaited(AppSetupStore.saveTempsSeriesColors(deviceId, _seriesColors));
    }
    return changed;
  }

  bool _alertAllowed(String key) =>
      key != 'chamber' && key != 'firepot' && key != 'set';

  TempsPillAlert _pillAlert(String key) {
    if (!_alertAllowed(key)) return TempsPillAlert.none;
    final alert = _alertF[key];
    if (alert == null || !alert.on) {
      return _ctrlAlertOn.contains(key)
          ? TempsPillAlert.armed
          : TempsPillAlert.none;
    }
    return _alertLatched.contains(key)
        ? TempsPillAlert.reached
        : TempsPillAlert.armed;
  }

  String _seriesLabel(String key, String fallback) {
    if (key == 'chamber' || key == 'firepot' || key == 'set') return fallback;
    if (isControllerMeatProbeKey(key)) return internalProbeLabel(key, _probeNames);
    final clean = sanitizeInternalProbeName(_probeNames[key] ?? '');
    return clean ?? fallback;
  }

  bool _labelLocked(String key) =>
      key == 'chamber' || key == 'firepot' || key == 'set';

  String? _controllerSlot(String key) {
    switch (key) {
      case 'chamber':
        return 'chamber';
      case 'firepot':
        return 'fire';
      case 'set':
        return 'set';
      case 'local:meat1':
        return 'p1';
      case 'local:meat2':
        return 'p2';
      case 'local:meat3':
        return 'p3';
      case 'local:meat4':
        return 'p4';
    }
    return null;
  }

  Future<void> _editSeries(String key, String fallbackLabel, Color fallbackColor) async {
    final locked = _labelLocked(key);
    final shown = _seriesLabel(key, fallbackLabel);
    final look = _seriesLook(key, fallbackColor);
    final meat = isControllerMeatProbeKey(key);
    final result = await showTempsSeriesEdit(
      context: context,
      title: locked ? fallbackLabel : shown,
      allowRename: !locked,
      name: locked ? fallbackLabel : shown,
      hint: fallbackLabel,
      nameMaxLength: meat ? controllerProbeNameMaxChars : internalProbeNameMaxChars,
      slots: look.slots,
      graphColor: look.graph,
      alertF: _alertAllowed(key) ? _alertF[key]?.fahrenheit : null,
      alertOn: _alertAllowed(key) && (_alertF[key]?.on ?? false),
      allowAlert: _alertAllowed(key),
      singleColor: !_alertAllowed(key),
      unitsFahrenheit: widget.link.state.value.unitsFahrenheit,
    );
    if (result == null || !mounted) return;
    String? graphHex;
    setState(() {
      if (result.reset) {
        if (!locked) _probeNames.remove(key);
        _seriesColors.remove(key);
        _alertF.remove(key);
        _alertLatched.remove(key);
        _alertSeenBelow.remove(key);
      } else {
        if (!locked) {
          final clean = meat
              ? sanitizeControllerProbeName(result.name)
              : sanitizeInternalProbeName(result.name);
          if (clean == null || clean == fallbackLabel) {
            _probeNames.remove(key);
          } else {
            _probeNames[key] = clean;
          }
        }
        final slots = result.slots.length == 3
            ? result.slots
            : [...result.slots, null, null, null].take(3).toList();
        final graph = result.graphColor ?? look.graph;
        final encoded = encodeTempsSeriesLook(slots, graph);
        _seriesColors[key] = encoded;
        graphHex = tempsSeriesColorHex(graph);
        final alert = result.alertF;
        if (alert == null) {
          _alertF.remove(key);
        } else {
          _alertF[key] = TempsSeriesAlert(
            fahrenheit: alert,
            on: result.alertOn,
          );
        }
        _alertLatched.remove(key);
        _alertSeenBelow.remove(key);
      }
    });
    final deviceId =
        _seriesPrefsDeviceId ?? ControllerRegistry.instance.activeDeviceId ?? '';
    await AppSetupStore.saveInternalProbeNames(deviceId, _probeNames);
    await AppSetupStore.saveTempsSeriesColors(deviceId, _seriesColors);
    await AppSetupStore.saveTempsAlerts(deviceId, _alertF);
    unawaited(PushNotify.instance.syncCloudAlerts(deviceId, _alertF));
    final slot = _controllerSlot(key);
    if (slot == null || widget.demo.running) return;
    final bars = !result.reset && slot.startsWith('p')
        ? [
            for (var i = 0; i < 3; i++)
              i < result.slots.length && result.slots[i] != null
                  ? tempsSeriesColorHex(result.slots[i]!)
                  : '',
          ].join(',')
        : null;
    try {
      await widget.link.applyTempsLook(
        slot: slot,
        reset: result.reset,
        name: locked ? null : _seriesLabel(key, fallbackLabel),
        colorHex: result.reset ? null : graphHex,
        bars: result.reset ? null : bars,
        alertOn: slot.startsWith('p')
            ? (!result.reset && result.alertF != null && result.alertOn)
            : null,
        alertF: slot.startsWith('p')
            ? (result.reset || result.alertF == null ? -1 : result.alertF)
            : null,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'.replaceFirst('Exception: ', ''))),
      );
    }
  }

  /// Absolute palette membership from the + menu.
  /// true -> active pill + line on; false -> pill gone, row moves to bottom.
  void _setPaletteSeries(String id, bool inPalette) {
    _paletteTouched = true;
    _rememberCloudChoice(id, inPalette);
    setState(() {
      _replaceKeySet(
        _palette,
        AllTempsProbeIdentity.withPaletteKey(
          _palette,
          id,
          included: inPalette,
        ),
      );
      _replaceKeySet(
        _enabled,
        AllTempsProbeIdentity.withPaletteKey(
          _enabled,
          id,
          included: inPalette,
        ),
      );
    });
    unawaited(_persistSeriesPrefs());
  }

  bool _onPalette(String id) =>
      AllTempsProbeIdentity.paletteContainsKey(_palette, id);

  bool _lineEnabled(String id) =>
      AllTempsProbeIdentity.paletteContainsKey(_enabled, id);

  AllTempsSeriesCatalogEntry? _catalogEntryForKey(
    String key,
    List<AllTempsSeriesCatalogEntry> catalog,
  ) {
    for (final e in catalog) {
      if (historyKeyForCatalogEntry(e) == key) return e;
    }
    final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(key);
    if (canon == null) return null;
    for (final e in catalog) {
      final c = AllTempsProbeIdentity.canonicalFromHistoryKey(
        historyKeyForCatalogEntry(e),
      );
      if (c == canon) return e;
    }
    return null;
  }

  double? _liveTempForPaletteKey(
    String key,
    bool demoOn,
    dynamic s,
    List<AllTempsSeriesCatalogEntry> catalog,
  ) {
    if (key == 'set') {
      if (demoOn) return s.setpointF as double?;
      if (_useVpsLiveFallback && widget.vpsSync.setpointF != null) {
        return widget.vpsSync.setpointF;
      }
      return s.setpointF as double?;
    }
    final e = _catalogEntryForKey(key, catalog);
    if (e != null) {
      final live = _liveTemp(e, demoOn, s);
      // The graph line and the tile must agree. A stale portal reading blanks
      // the tile while the line still has its last sample.
      if (live == null && key.startsWith('cloud:')) {
        return _latestGraphTemp(key, demoOn);
      }
      return live;
    }
    if (key == 'chamber') {
      if (!demoOn && !_localCoreTempsLive && s.chamberF == null) {
        return widget.vpsSync.chamberF;
      }
      return s.chamberF as double?;
    }
    if (key == 'firepot') {
      final fp = s.firepotF as double?;
      if (!demoOn && !_localCoreTempsLive && fp == null) {
        return widget.vpsSync.firepotF;
      }
      return fp;
    }
    return null;
  }

  Color _colorFor(int index, AllTempsSeriesCatalogEntry e) {
    final key = historyKeyForCatalogEntry(e);
    final Color base;
    if (e.kind == AllTempsSeriesKind.chamber) {
      base = _chamberColor;
    } else if (e.kind == AllTempsSeriesKind.firepot) {
      base = _firepotColor;
    } else if (e.kind == AllTempsSeriesKind.setpoint) {
      base = _setColor;
    } else if (isControllerMeatProbeKey(key)) {
      final ix = controllerMeatProbeSlots.indexWhere((s) => s.$1 == key);
      base = _probeColors[ix >= 0 ? ix : index % _probeColors.length];
    } else {
      base = e.color ?? _probeColors[index % _probeColors.length];
    }
    return _seriesColor(key, base);
  }

  bool get _useVpsLiveFallback {
    if (widget.demo.running || _localCoreTempsLive) return false;
    return widget.link.state.value.chamberF == null;
  }

  /// Narrowest tile that shows the longest name and a full reading.
  double _integrationTileMin(BuildContext context, List<String> labels) {
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text, double size, FontWeight weight) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: size, fontWeight: weight),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      return tp.width;
    }

    var name = 0.0;
    for (final label in labels) {
      final w = measure(label.isEmpty ? 'Probe' : label, 11, FontWeight.w600);
      if (w > name) name = w;
    }
    final temp = measure('888.8', 13, FontWeight.w700);
    // Padding, border, gap, and room for the alert bell.
    return (name + temp + 16 + 3 + 6 + 18).ceilToDouble().clamp(72.0, 260.0);
  }

  /// Newest sample on the graph line for this series, or null.
  double? _latestGraphTemp(String key, bool demoOn) {
    final samples = _historyForKey(key, demoOn).samples;
    if (samples.isEmpty) return null;
    var best = samples.first;
    for (final s in samples) {
      if (s.at.isAfter(best.at)) best = s;
    }
    return best.f.isFinite ? best.f : null;
  }

  double? _liveTemp(AllTempsSeriesCatalogEntry e, bool demoOn, dynamic s) {
    switch (e.kind) {
      case AllTempsSeriesKind.chamber:
        if (!demoOn && !_localCoreTempsLive && s.chamberF == null) {
          return widget.vpsSync.chamberF;
        }
        return s.chamberF as double?;
      case AllTempsSeriesKind.firepot:
        final fp = s.firepotF as double?;
        if (!demoOn && !_localCoreTempsLive && fp == null) {
          return widget.vpsSync.firepotF;
        }
        return fp;
      case AllTempsSeriesKind.setpoint:
        if (_useVpsLiveFallback && widget.vpsSync.setpointF != null) {
          return widget.vpsSync.setpointF;
        }
        return s.setpointF as double;
      case AllTempsSeriesKind.localProbe:
        return e.live?.tempF;
      case AllTempsSeriesKind.cloudProbe:
        return _cloudProbePillTemp(e, demoOn);
    }
  }

  /// Pill `--` when the integration has no current reading. A ThermoWorks
  /// probe that has stopped transmitting is not live, even if the cloud
  /// still has its last channel value or the graph has an older point.
  double? _cloudProbePillTemp(AllTempsSeriesCatalogEntry e, bool demoOn) {
    if (demoOn) return e.live?.tempF;
    final key = historyKeyForCatalogEntry(e);
    if (e.live?.thermoworksStale == true) return null;
    return e.live?.tempF ?? _cloudLiveFromIntegrations(key);
  }

  Duration get _window {
    if (widget.demo.running && _demoFullSpan) return widget.demo.graphWindow;
    return AllTempsTimeWindows.durations[
        _windowPreset.clamp(0, AllTempsTimeWindows.durations.length - 1)];
  }

  List<AllTempsSeriesCatalogEntry> _localProbeEntries(
    List<AllTempsSeriesCatalogEntry> catalog,
  ) {
    return catalog
        .where((e) => e.kind == AllTempsSeriesKind.localProbe)
        .take(4)
        .toList();
  }

  /// Merge live catalog with palette cloud keys so restored pills show before
  /// the first VPS probe payload arrives.
  List<AllTempsSeriesCatalogEntry> _withSelectedProbes(
    List<AllTempsSeriesCatalogEntry> catalog,
  ) {
    final present = <String>{};
    for (final e in catalog) {
      final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(
        historyKeyForCatalogEntry(e),
      );
      if (canon != null) present.add(canon);
    }
    final out = List<AllTempsSeriesCatalogEntry>.from(catalog);
    for (final key in _palette) {
      if (!key.startsWith('cloud:')) continue;
      final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(key);
      if (canon == null || present.contains(canon)) continue;
      out.add(
        AllTempsSeriesCatalogEntry(
          id: AllTempsProbeIdentity.cloudHistoryKey(canon),
          label: AllTempsProbeIdentity.friendlyLabelForHistoryKey(key),
          kind: AllTempsSeriesKind.cloudProbe,
        ),
      );
      present.add(canon);
    }
    return out;
  }

  List<AllTempsSeriesCatalogEntry> _remoteProbeEntries(
    List<AllTempsSeriesCatalogEntry> catalog,
  ) {
    return catalog
        .where((e) => e.kind == AllTempsSeriesKind.cloudProbe)
        .toList();
  }

  bool _seriesInView(AllTempsSeriesKind kind) {
    switch (_view) {
      case _TempsView.all:
        return true;
      case _TempsView.cook:
        return kind == AllTempsSeriesKind.chamber ||
            kind == AllTempsSeriesKind.setpoint;
      case _TempsView.meats:
        return kind == AllTempsSeriesKind.localProbe ||
            kind == AllTempsSeriesKind.cloudProbe;
      case _TempsView.fire:
        return kind == AllTempsSeriesKind.firepot;
    }
  }

  List<TempsListEntry> _listEntries({
    required bool demoOn,
    required DeviceState s,
    required bool showFirepot,
    required List<AllTempsSeriesCatalogEntry> catalog,
    required bool Function(String key) listed,
    required double setF,
  }) {
    final rows = <TempsListEntry>[];
    void add({
      required String key,
      required String name,
      required Color fallback,
      double? setPoint,
      bool chamberBar = false,
      bool meat = false,
      bool integration = false,
    }) {
      final temp = _liveTempForPaletteKey(key, demoOn, s, catalog);
      final alert = _pillAlert(key);
      final saved = _alertF[key];
      rows.add(
        TempsListEntry(
          name: name,
          tempF: temp,
          setF: setPoint,
          targetF: alert != TempsPillAlert.none && saved != null && saved.on
              ? saved.fahrenheit
              : null,
          color: _seriesColor(key, fallback),
          enabled: _lineEnabled(key),
          noProbe: meat && temp == null,
          chamberBar: chamberBar,
          integration: integration,
          alert: alert,
          onTap: () => _toggleGraphSeries(key),
          onLongPress: () => _editSeries(key, name, fallback),
        ),
      );
    }

    if (_onPalette('chamber')) {
      add(
        key: 'chamber',
        name: 'Chamber',
        fallback: _chamberColor,
        setPoint: setF,
        chamberBar: true,
      );
    }
    if (showFirepot && _onPalette('firepot')) {
      add(key: 'firepot', name: 'Firepot', fallback: _firepotColor);
    }
    for (var i = 0; i < controllerMeatProbeSlots.length; i++) {
      final key = controllerMeatProbeSlots[i].$1;
      if (!_onPalette(key)) continue;
      add(
        key: key,
        name: _seriesLabel(key, controllerMeatProbeSlots[i].$2),
        fallback: _probeColors[i],
        meat: true,
      );
    }
    for (final probe in _remoteProbeEntries(catalog)) {
      final key = historyKeyForCatalogEntry(probe);
      if (!listed(key) || !_onPalette(key)) continue;
      final label = AllTempsProbeLabels.stripRemoteWord(
        _seriesLabel(key, AllTempsProbeLabels.stripRemoteWord(probe.label)),
      );
      if (label.isEmpty) continue;
      add(
        key: key,
        name: label,
        fallback: probe.color ?? _probeColors[0],
        integration: true,
      );
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final demoOn = widget.demo.running;
    final s = demoOn ? widget.demo.state : widget.link.state.value;
    final showFirepot = widget.link.viewOnly ? s.firepotTc : true;
    final liveCatalog = demoOn
        ? buildAllTempsSeriesCatalog(widget.demo.state, includeFirepot: true)
        : buildAllTempsSeriesCatalog(
            s,
            vpsCloudProbes: widget.vpsSync.cloudProbes,
            includeFirepot: showFirepot,
          );
    final catalog = _withSelectedProbes(liveCatalog);
    final plotEntries = catalog.toList();
    final menuRows = [
      for (final row in buildAllTempsMenuRows(
        catalog: liveCatalog,
        includeFirepot: showFirepot,
      ))
        AllTempsPaletteRow(
          key: row.key,
          label: _seriesLabel(row.key, row.label),
          catalog: row.catalog,
          source: row.source,
          reading: _menuReading(row.key, demoOn, s, liveCatalog),
        ),
    ];
    final menuKeys = {for (final row in menuRows) row.key};
    bool listedInMenu(String key) =>
        AllTempsProbeIdentity.paletteContainsKey(menuKeys, key);
    final setF = demoOn
        ? s.setpointF
        : (_useVpsLiveFallback && widget.vpsSync.setpointF != null
            ? widget.vpsSync.setpointF!
            : s.setpointF);

    final probes = _localProbeEntries(catalog);
    // Unchecked portal probes stay under Add to list. The row only draws
    // the ones still checked.
    final remoteProbes = _remoteProbeEntries(catalog)
        .where((p) {
          final key = historyKeyForCatalogEntry(p);
          return listedInMenu(key) && _onPalette(key);
        })
        .toList();
    final graphSeries = <AllTempsGraphSeries>[
      for (var i = 0; i < plotEntries.length; i++)
        if (_seriesInView(plotEntries[i].kind) &&
            _onPalette(historyKeyForCatalogEntry(plotEntries[i])) &&
            listedInMenu(historyKeyForCatalogEntry(plotEntries[i])))
          AllTempsGraphSeries(
            id: historyKeyForCatalogEntry(plotEntries[i]),
            label: () {
              final key = historyKeyForCatalogEntry(plotEntries[i]);
              final probeIx = probes.indexWhere(
                (p) => historyKeyForCatalogEntry(p) == key,
              );
              final raw = _seriesLabel(
                key,
                probeIx >= 0 ? 'P${probeIx + 1}' : plotEntries[i].label,
              );
              return AllTempsProbeLabels.stripRemoteWord(raw);
            }(),
            color: () {
              return _colorFor(i, plotEntries[i]);
            }(),
            history: _historyForKey(
              historyKeyForCatalogEntry(plotEntries[i]),
              demoOn,
            ),
            enabled: _lineEnabled(historyKeyForCatalogEntry(plotEntries[i])),
            dashed: plotEntries[i].kind == AllTempsSeriesKind.setpoint,
            step: plotEntries[i].kind == AllTempsSeriesKind.setpoint,
            rightAxis: _view == _TempsView.all &&
                plotEntries[i].kind == AllTempsSeriesKind.firepot,
          ),
    ];
    final showSetLine = _seriesInView(AllTempsSeriesKind.setpoint) &&
        _onPalette('set') &&
        _lineEnabled('set');
    final setHist = _historyForKey('set', demoOn);
    final setHasHistory = setHist.samples.isNotEmpty;
    final String plotTitle = switch (_view) {
      _TempsView.all => 'CHAMBER & PROBES',
      _TempsView.cook => 'CHAMBER',
      _TempsView.meats => 'MEAT PROBES',
      _TempsView.fire => 'FIRE POT',
    };
    final String? plotTitleRight =
        _view == _TempsView.all && showFirepot ? 'FIRE POT' : null;
    final listEntries = _listEntries(
      demoOn: demoOn,
      s: s,
      showFirepot: showFirepot,
      catalog: catalog,
      listed: listedInMenu,
      setF: setF,
    );

    return Scaffold(
      backgroundColor: CookTheme.bgTop,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: CookTheme.pageGradient),
        child: SafeArea(
          bottom: false,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: Clip.none,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (widget.listView)
                  TempsListView(
                    entries: listEntries,
                    unitsFahrenheit: s.unitsFahrenheit,
                    cookStartedAt: demoOn ? widget.demo.cookStartedAt : null,
                    plusOpen: _seriesMenuOpen,
                    onPlus: () => setState(
                      () => _seriesMenuOpen = !_seriesMenuOpen,
                    ),
                  )
                else
                Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ActiveControllerPlateForLink(
                link: widget.link,
                cookTheme: true,
                centered: true,
                showDeviceId: false,
                useConnectedBadgeTypography: true,
              ),
              // Same 6 px gap as between pill rows (Chamber/Set/Fire -> P1).
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.fromLTRB(10, 0, 16, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    () {
                      final coreKeys = <(String id, String label, Color color)>[
                        if (_onPalette('chamber'))
                          ('chamber', 'Chamber', _seriesColor('chamber', _chamberColor)),
                        if (_onPalette('set'))
                          ('set', 'Set', _seriesColor('set', _setColor)),
                        if (_onPalette('firepot') && showFirepot)
                          ('firepot', 'Fire', _seriesColor('firepot', _firepotColor)),
                      ];
                      if (coreKeys.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            for (var i = 0; i < coreKeys.length; i++) ...[
                              if (i > 0) const SizedBox(width: 4),
                              Expanded(
                                child: () {
                                  final id = coreKeys[i].$1;
                                  return AllTempsSeriesChip(
                                    label: coreKeys[i].$2,
                                    tempF: id == 'set'
                                        ? setF
                                        : _liveTempForPaletteKey(
                                            id,
                                            demoOn,
                                            s,
                                            catalog,
                                          ),
                                    color: coreKeys[i].$3,
                                    barSlots: _seriesSlots(
                                      id,
                                      id == 'chamber'
                                          ? _chamberColor
                                          : id == 'set'
                                              ? _setColor
                                              : _firepotColor,
                                    ),
                                    enabled: _lineEnabled(id),
                                    alert: _pillAlert(id),
                                    onToggle: () => _toggleGraphSeries(id),
                                    onLongPress: () => _editSeries(
                                      id,
                                      coreKeys[i].$2,
                                      id == 'chamber'
                                          ? _chamberColor
                                          : id == 'set'
                                              ? _setColor
                                              : _firepotColor,
                                    ),
                                    showCheck: false,
                                  );
                                }(),
                              ),
                            ],
                          ],
                        ),
                      );
                    }(),
                    () {
                      final haPanel = widget.link.capabilities.embedded;
                      // Unchecked probes stay in the All Temps chooser only.
                      final slots = [
                        for (var i = 0;
                            i < controllerMeatProbeSlots.length;
                            i++)
                          if (_onPalette(controllerMeatProbeSlots[i].$1))
                            (i, controllerMeatProbeSlots[i]),
                      ];
                      if (slots.isEmpty) return const SizedBox.shrink();
                      return TempsProbeCarousel(
                        title: kTempsOnGrillProbesSectionTitle,
                        fitMinWidth: haPanel ? 60 : null,
                        children: [
                          for (final slot in slots)
                            () {
                              final i = slot.$1;
                              final key = slot.$2.$1;
                              final fallback = _probeColors[i];
                              return AllTempsSeriesChip(
                                label: _seriesLabel(key, slot.$2.$2),
                                tempF: _liveTempForPaletteKey(
                                  key,
                                  demoOn,
                                  s,
                                  catalog,
                                ),
                                color: _seriesColor(key, fallback),
                                barSlots: _seriesSlots(key, fallback),
                                enabled: _lineEnabled(key),
                                alert: _pillAlert(key),
                                onToggle: () => _toggleGraphSeries(key),
                                onLongPress: () => _editSeries(
                                  key,
                                  slot.$2.$2,
                                  fallback,
                                ),
                                showCheck: false,
                              );
                            }(),
                        ],
                      );
                    }(),
                    () {
                      final chips = <Widget>[];
                      for (var ix = 0; ix < remoteProbes.length; ix++) {
                        final probe = remoteProbes[ix];
                        final key = historyKeyForCatalogEntry(probe);
                        final label = AllTempsProbeLabels.stripRemoteWord(
                          probe.label,
                        );
                        if (label.isEmpty) continue;
                        final base = probe.color ?? _colorFor(ix, probe);
                        chips.add(
                          AllTempsSeriesChip(
                            label: _seriesLabel(key, label),
                            tempF: _liveTempForPaletteKey(
                              key,
                              demoOn,
                              s,
                              catalog,
                            ),
                            color: _seriesColor(key, base),
                            barSlots: _seriesSlots(key, base),
                            enabled: _lineEnabled(key),
                            alert: _pillAlert(key),
                            onToggle: () => _toggleGraphSeries(key),
                            onLongPress: () => _editSeries(key, label, base),
                            showCheck: false,
                          ),
                        );
                      }
                      if (chips.isEmpty) return const SizedBox.shrink();
                      return TempsProbeCarousel(
                        title: 'Temp Probe Integrations',
                        fitMinWidth: widget.link.capabilities.embedded
                            ? _integrationTileMin(context, [
                                for (final probe in remoteProbes)
                                  AllTempsProbeLabels.stripRemoteWord(
                                    _seriesLabel(
                                      historyKeyForCatalogEntry(probe),
                                      AllTempsProbeLabels.stripRemoteWord(
                                        probe.label,
                                      ),
                                    ),
                                  ),
                              ])
                            : null,
                        children: chips,
                      );
                    }(),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: AllTempsMultiGraph(
                          key: ValueKey<String>('$_view-$_windowPreset'),
                          series: graphSeries,
                          window: _window,
                          unitsFahrenheit: s.unitsFahrenheit,
                          setpointF:
                              showSetLine && !setHasHistory ? setF : null,
                          elapsedOrigin:
                              demoOn ? widget.demo.cookStartedAt : null,
                          plotTitle: plotTitle,
                          plotTitleRight: plotTitleRight,
                          plotTitleColor: _view == _TempsView.fire
                              ? _seriesColor('firepot', _firepotColor)
                              : _seriesColor('chamber', _chamberColor),
                          plotTitleRightColor: _seriesColor('firepot', _firepotColor),
                          showValueTags: widget.visible,
                          doorEvents: demoOn ||
                                  (_view != _TempsView.all &&
                                      _view != _TempsView.cook)
                              ? const []
                              : _doorMarks(),
                        ),
                      ),
                      AllTempsWindowChipsRow(
                        selectedWindow: _window,
                        onPresetTap: (i) => setState(() {
                          _demoFullSpan = false;
                          _windowPreset = i;
                        }),
                        extraLabel: demoOn ? '18h' : null,
                        extraWindow: demoOn ? DemoCook.cookDuration : null,
                        onExtraTap: demoOn
                            ? () => setState(() => _demoFullSpan = true)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
                if (_seriesMenuOpen) ...[
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _seriesMenuOpen = false),
                      child: const ColoredBox(color: Color(0x59000000)),
                    ),
                  ),
                  Positioned(
                    top: 44,
                    left: 16,
                    right: 16,
                    child: AllTempsSeriesMenuPanel(
                      rows: menuRows,
                      // Fresh copy every build so the panel never shares the
                      // mutable parent set (avoids silent no-op toggles).
                      inPalette: Set<String>.from(_palette),
                      alertOn: {
                        for (final entry in _alertF.entries)
                          if (entry.value.on && _alertAllowed(entry.key)) entry.key,
                        ..._ctrlAlertOn,
                      },
                      onSetInPalette: _setPaletteSeries,
                      onRenameInternal: (key) {
                        var fallback = key;
                        var base = CookTheme.fg;
                        if (key == 'chamber') {
                          fallback = 'Chamber';
                          base = _chamberColor;
                        } else if (key == 'firepot') {
                          fallback = 'Fire';
                          base = _firepotColor;
                        } else if (key == 'set') {
                          fallback = 'Set';
                          base = _setColor;
                        } else if (isControllerMeatProbeKey(key)) {
                          fallback = internalProbeLabel(key, const {});
                          final ix = controllerMeatProbeSlots.indexWhere(
                            (slot) => slot.$1 == key,
                          );
                          base = _probeColors[ix >= 0 ? ix : 0];
                        } else {
                          for (final e in liveCatalog) {
                            if (historyKeyForCatalogEntry(e) != key) continue;
                            fallback = AllTempsProbeLabels.stripRemoteWord(e.label);
                            base = e.color ?? _probeColors[0];
                            break;
                          }
                        }
                        _editSeries(key, fallback, base);
                      },
                      onClose: () => setState(() => _seriesMenuOpen = false),
                      onRefresh: demoOn || !_showPortalRefresh
                          ? null
                          : () => unawaited(_refreshFromVps(userInitiated: true)),
                      refreshBusy: _vpsRefreshing,
                      refreshLabel: _haEmbedded
                          ? 'Refresh probes'
                          : 'Refresh from online portal',
                      refreshBusyLabel: _haEmbedded
                          ? 'Refreshing probes...'
                          : 'Refreshing online portal...',
                    ),
                  ),
                ],
                if (!widget.listView)
                  Positioned(
                    top: 2,
                    right: 10,
                    child: AllTempsSeriesMenuButton(
                      open: _seriesMenuOpen,
                      onPressed: () => setState(
                        () => _seriesMenuOpen = !_seriesMenuOpen,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
