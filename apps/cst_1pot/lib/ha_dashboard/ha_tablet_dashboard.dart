import 'dart:async';

import 'package:flutter/material.dart';

import '../all_temps_palette.dart';
import '../all_temps_probe_identity.dart';
import '../all_temps_series_catalog.dart';
import '../all_temps_time_windows.dart';
import '../all_temps_vps_sync.dart';
import '../app_setup_store.dart';
import '../controller_registry.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../ha/ha_alerts_settings_api.dart';
import '../ha/ha_grill_list_row.dart';
import '../models/device_state.dart';
import '../models/esphome_entities.dart';
import '../portal_api.dart';
import '../setpoint_history.dart';
import '../temp_history.dart';
import '../temp_units.dart';
import '../temps_series_look.dart';
import '../widgets/all_temps_series_chip.dart';
import '../widgets/all_temps_series_menu.dart';
import '../widgets/temps_series_edit_dialog.dart';
import 'ha_tablet_control.dart';
import 'ha_tablet_graph.dart';
import 'ha_tablet_left_panel.dart';
import 'ha_tablet_metrics.dart';
import 'ha_tablet_theme.dart';

/// Full-height HA tablet dashboard: left cook panel plus the selected section.
class HaTabletDashboard extends StatefulWidget {
  const HaTabletDashboard({
    super.key,
    required this.link,
    required this.demo,
    required this.vpsSync,
    required this.tabIndex,
    required this.onSelectTab,
    required this.section,
    this.onSwitchController,
    this.haControllerList,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final AllTempsVpsSync vpsSync;
  final int tabIndex;
  final ValueChanged<int> onSelectTab;
  final Widget section;
  final Future<void> Function(String deviceId)? onSwitchController;

  /// HA panel hamburger menu. When set, Controllers comes from this list
  /// (`chain_smoker/list_grills`) instead of saved phone/portal profiles.
  final Future<List<HaGrillListRow>> Function()? haControllerList;

  @override
  State<HaTabletDashboard> createState() => _HaTabletDashboardState();
}

class _HaTabletDashboardState extends State<HaTabletDashboard>
    with WidgetsBindingObserver {
  final TempHistory _chamber = TempHistory(maxSamples: 12000);
  final TempHistory _firepot = TempHistory(maxSamples: 12000);
  final TempHistory _setHist = TempHistory(maxSamples: 12000);
  final Map<String, TempHistory> _probeHist = {};
  final Set<String> _enabled = {'chamber', 'set', 'firepot'};
  final Set<String> _palette = {};
  final Map<String, String> _probeNames = {};
  final Map<String, String> _seriesColors = {};
  final Map<String, TempsSeriesAlert> _alerts = {};
  int _windowIdx = 6;
  double? _optSet;
  String? _optMode;
  int? _optPill;
  int _pillSeq = 0;
  String? _cmdError;
  DateTime? _stepDeadline;
  int _clockStep = -2;
  int _shownRemainS = -1;
  bool _haPortalSignedIn = false;
  Timer? _setTimer;
  Timer? _clock;
  List<PortalRecipe> _recipes = const [];
  bool _pushAlertsOn = true;

  static const _probeFallback = [
    Color(0xFF22D3EE),
    Color(0xFF60A5FA),
    Color(0xFFA78BFA),
    Color(0xFFA1A1AA),
    Color(0xFFF97316),
  ];

  DeviceState get _state =>
      widget.demo.running ? widget.demo.state : widget.link.state.value;

  bool get _demoOn => widget.demo.running;

  bool get _controlsEnabled =>
      !_demoOn ? !widget.link.controlLocked : true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.link.state.addListener(_onLive);
    widget.demo.addListener(_onLive);
    widget.vpsSync.addListener(_onLive);
    widget.link.controllerSwitchTick.addListener(_onSwitch);
    _attachGraphHistories();
    unawaited(_backfillGraphs());
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _tickStepClock();
      setState(() {});
    });
    _onLive();
    unawaited(_loadPrefs());
    unawaited(_loadRecipes());
    unawaited(_loadAlerts());
    unawaited(_loadHaPortalSignedIn());
  }

  Future<void> _loadHaPortalSignedIn() async {
    if (!widget.link.capabilities.embedded) return;
    final signedIn = await widget.link.portalSignedIn();
    if (!mounted || signedIn == _haPortalSignedIn) return;
    setState(() => _haPortalSignedIn = signedIn);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_demoOn) {
      unawaited(_backfillGraphs());
    }
  }

  void _attachGraphHistories() {
    widget.vpsSync.attachChamberHistory(_chamber);
    widget.vpsSync.attachSetpointHistory(_setHist);
    widget.vpsSync.attachFirepotHistory(_firepot);
    for (final entry in _probeHist.entries) {
      widget.vpsSync.attachLocalProbeHistory(entry.key, entry.value);
    }
  }

  void _detachGraphHistories() {
    widget.vpsSync.detachChamberHistory(_chamber);
    widget.vpsSync.detachSetpointHistory(_setHist);
    widget.vpsSync.detachFirepotHistory(_firepot);
    for (final entry in _probeHist.entries) {
      widget.vpsSync.detachLocalProbeHistory(entry.key, entry.value);
    }
  }

  Future<void> _backfillGraphs() async {
    if (_demoOn || !widget.link.capabilities.probeFeed) return;
    await widget.vpsSync.refreshNow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _detachGraphHistories();
    _setTimer?.cancel();
    _clock?.cancel();
    widget.link.state.removeListener(_onLive);
    widget.demo.removeListener(_onLive);
    widget.vpsSync.removeListener(_onLive);
    widget.link.controllerSwitchTick.removeListener(_onSwitch);
    super.dispose();
  }

  void _onSwitch() {
    _detachGraphHistories();
    _chamber.clear();
    _firepot.clear();
    _setHist.clear();
    _probeHist.clear();
    _attachGraphHistories();
    unawaited(_backfillGraphs());
    _optSet = null;
    _optMode = null;
    unawaited(_loadPrefs());
    unawaited(_loadRecipes());
    unawaited(_loadAlerts());
    if (mounted) setState(() {});
  }

  Future<void> _loadPrefs() async {
    final deviceId =
        ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    final names = await AppSetupStore.loadInternalProbeNames(deviceId);
    final colors = await AppSetupStore.loadTempsSeriesColors(deviceId);
    final alerts = await AppSetupStore.loadTempsAlerts(deviceId);
    final palette = await AppSetupStore.loadAllTempsPaletteForDevice(deviceId);
    if (!mounted) return;
    setState(() {
      _probeNames
        ..clear()
        ..addAll(names);
      _seriesColors
        ..clear()
        ..addAll(colors);
      _alerts
        ..clear()
        ..addAll(alerts);
      _palette
        ..clear()
        ..addAll(palette);
      _enabled
        ..clear()
        ..addAll({'chamber', 'set', 'firepot', ...palette});
      _seedDefaultProbes(_state);
    });
  }

  Future<void> _loadRecipes() async {
    try {
      final list = await widget.link.fetchHaRecipes();
      if (!mounted) return;
      setState(() => _recipes = list.recipes);
    } catch (_) {}
  }

  Future<void> _loadAlerts() async {
    final api = widget.link.alertsSettings;
    final entryId = widget.link.haEntryId;
    if (api is! HaAlertsSettingsApi || entryId == null || entryId.isEmpty) {
      return;
    }
    try {
      final settings = await api.loadSettings(entryId);
      if (!mounted) return;
      setState(() => _pushAlertsOn = settings.enabled);
    } catch (_) {}
  }

  void _seedDefaultProbes(DeviceState s) {
    if (_palette.any((k) => k != 'chamber' && k != 'set' && k != 'firepot')) {
      return;
    }
    for (final e in _probeEntries(s).take(2)) {
      final key = historyKeyForCatalogEntry(e);
      _palette.add(key);
      _enabled.add(key);
    }
  }

  void _onLive() {
    final s = _state;
    _seedDefaultProbes(s);
    if (_demoOn) {
      if (mounted) setState(() {});
      return;
    }
    _chamber.push(s.chamberF);
    _firepot.push(s.firepotF);
    _setHist.push(
      liveSetpointSampleF(
        grillDataLive: s.grillDataLive,
        live: widget.link.latestLive,
        fallbackF: s.setpointF,
      ),
    );
    for (final entry in _catalog(s)) {
      if (entry.kind != AllTempsSeriesKind.localProbe &&
          entry.kind != AllTempsSeriesKind.cloudProbe) {
        continue;
      }
      final key = historyKeyForCatalogEntry(entry);
      final hist = _probeHist.putIfAbsent(key, () {
        final created = TempHistory(maxSamples: 12000);
        if (key.startsWith('local:')) {
          widget.vpsSync.attachLocalProbeHistory(key, created);
        }
        return created;
      });
      hist.push(entry.live?.tempF);
    }
    if (_optSet != null && (s.setpointF - _optSet!).abs() < 0.6) {
      _optSet = null;
    }
    if (_optMode != null) {
      if (_optMode == 'Off' && !s.go) _optMode = null;
      if (_optMode == 'Heat' && s.go && s.cookMode == 'Heat') _optMode = null;
      if (_optMode == 'Smoke' && s.go && s.cookMode == 'Smoke') _optMode = null;
    }
    _maybeReanchorStepClock(s);
    if (mounted) setState(() {});
  }

  void _maybeReanchorStepClock(DeviceState s) {
    final running = s.recipeStatus.trim().toLowerCase() == 'running';
    if (!running || s.recipeWaitTemp || s.recipeRemainingS < 0) {
      _stepDeadline = null;
      _clockStep = s.recipeStep;
      _shownRemainS = -1;
      return;
    }
    if (s.recipeSuspended) {
      if (_stepDeadline != null) {
        final left = _stepDeadline!.difference(DateTime.now()).inSeconds;
        _shownRemainS = left < 0 ? 0 : left;
      } else {
        _shownRemainS = s.recipeRemainingS;
      }
      _stepDeadline = null;
      _clockStep = s.recipeStep;
      return;
    }
    final stepChanged = s.recipeStep != _clockStep;
    if (_stepDeadline == null || stepChanged) {
      _stepDeadline = DateTime.now().add(Duration(seconds: s.recipeRemainingS));
      _clockStep = s.recipeStep;
      _shownRemainS = s.recipeRemainingS;
      return;
    }
    final local = _stepDeadline!.difference(DateTime.now()).inSeconds;
    if ((local - s.recipeRemainingS).abs() > 2) {
      _stepDeadline = DateTime.now().add(Duration(seconds: s.recipeRemainingS));
      _shownRemainS = s.recipeRemainingS;
    }
  }

  void _tickStepClock() {
    final deadline = _stepDeadline;
    if (deadline == null) return;
    final left = deadline.difference(DateTime.now()).inSeconds;
    _shownRemainS = left < 0 ? 0 : left;
  }

  List<AllTempsSeriesCatalogEntry> _catalog(DeviceState s) {
    return buildAllTempsSeriesCatalog(
      s,
      vpsCloudProbes: widget.vpsSync.cloudProbes,
    );
  }

  List<AllTempsSeriesCatalogEntry> _probeEntries(DeviceState s) {
    return [
      for (final e in _catalog(s))
        if (e.kind == AllTempsSeriesKind.localProbe ||
            e.kind == AllTempsSeriesKind.cloudProbe)
          e,
    ];
  }

  String _labelFor(AllTempsSeriesCatalogEntry e) {
    final key = historyKeyForCatalogEntry(e);
    final custom = _probeNames[key];
    if (custom != null && custom.trim().isNotEmpty) return custom.trim();
    return e.label;
  }

  Color _colorFor(String key, Color fallback) {
    final stored = _seriesColors[key];
    if (stored == null) return fallback;
    return parseTempsSeriesLook(stored, fallback).graph;
  }

  TempsPillAlert _alertFor(String key, double? tempF) {
    final alert = _alerts[key];
    if (alert == null || !alert.on) return TempsPillAlert.none;
    if (tempF != null && tempF >= alert.fahrenheit) return TempsPillAlert.reached;
    return TempsPillAlert.armed;
  }

  TempHistory _historyFor(String key) {
    if (_demoOn) {
      if (key == 'chamber') return widget.demo.chamberHist;
      if (key == 'firepot') return widget.demo.firepotHist;
      if (key == 'set') return widget.demo.setpointHist;
      return widget.demo.probeHistFor(key);
    }
    if (key == 'chamber') return _chamber;
    if (key == 'firepot') return _firepot;
    if (key == 'set') return _setHist;
    return _probeHist.putIfAbsent(key, () {
      final created = TempHistory(maxSamples: 12000);
      if (key.startsWith('local:')) {
        widget.vpsSync.attachLocalProbeHistory(key, created);
      }
      return created;
    });
  }

  bool _canSkipRecipeStep(DeviceState s) {
    if (!_controlsEnabled) return false;
    return s.recipeStatus.trim().toLowerCase() == 'running';
  }

  /// Same prompt and commands as the Recipes page step list.
  Future<void> _askSkipStep(int index) async {
    final active = _state.recipeStep;
    final later = index > active;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('recipe-step-dialog'),
        title: const Text('This step'),
        content: Text(
          later
              ? 'Skip grays this step out. It is skipped when the cook reaches it. Continue keeps it.'
              : 'Skip moves to the next step. Continue stays on this step.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'continue'),
            child: const Text('Continue'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'skip'),
            child: const Text('Skip'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    try {
      if (choice == 'skip') {
        if (_demoOn) {
          widget.demo.skipRecipe();
        } else if (later) {
          await widget.link.markRecipeSkip(index);
        } else {
          await widget.link.skipRecipe();
        }
      } else if (choice == 'continue') {
        if (_demoOn) {
          widget.demo.resumeRecipe();
        } else if (later) {
          await widget.link.clearRecipeSkip(index);
        } else {
          await widget.link.continueRecipe();
        }
      }
    } catch (e) {
      if (mounted) setState(() => _cmdError = '$e'.replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _runCmd(Future<void> action) async {
    if (_demoOn) return;
    setState(() => _cmdError = null);
    try {
      await action;
    } catch (e) {
      if (mounted) setState(() => _cmdError = e.toString());
    }
  }

  Future<void> _tapOff() async {
    if (_demoOn) {
      widget.demo.powerOff();
      return;
    }
    final s = widget.link.state.value;
    final recipeOn = s.recipeStatus.trim().toLowerCase() == 'running' ||
        s.recipeWaiting;
    if (recipeOn) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: const Text('Are you sure you want to cancel the recipe?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('No'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yes'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      await _runCmd(widget.link.cancelWaitingRecipe());
    }
    setState(() => _optMode = 'Off');
    await _runCmd(widget.link.powerOff());
  }

  Future<void> _tapMode(String mode) async {
    if (_demoOn) {
      widget.demo.setCookMode(mode);
      return;
    }
    setState(() => _optMode = mode);
    await _runCmd(widget.link.engageCookMode(mode));
  }

  Future<void> _tapSmokePill(int pill) async {
    if (_demoOn) {
      widget.demo.setPLevel(Cs1PotEntities.pLevelForSmokePill(pill));
      setState(() {});
      return;
    }
    final seq = ++_pillSeq;
    setState(() => _optPill = pill);
    try {
      await widget.link.setPLevel(Cs1PotEntities.pLevelForSmokePill(pill));
      if (mounted && seq == _pillSeq) {
        final live = Cs1PotEntities.smokePillForPLevel(_state.pLevel);
        setState(() => _optPill = live == pill ? null : _optPill);
      }
    } catch (_) {
      if (mounted && seq == _pillSeq) setState(() => _optPill = null);
    }
  }

  void _nudgeSet(int dir) {
    if (_state.cookMode == 'Smoke' && _state.go) return;
    final cur = _optSet ?? _state.setpointF;
    final next = (cur + dir * 5).clamp(140.0, 450.0);
    if (_demoOn) {
      widget.demo.setSetpoint(next);
      return;
    }
    setState(() => _optSet = next);
    _setTimer?.cancel();
    _setTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(_runCmd(widget.link.setSetpoint(next)));
    });
  }

  void _toggleKey(String key) {
    setState(() {
      if (_enabled.contains(key)) {
        _enabled.remove(key);
      } else {
        _enabled.add(key);
        _palette.add(key);
      }
    });
    unawaited(_savePalette());
  }

  Future<void> _savePalette() async {
    final deviceId =
        ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    await AppSetupStore.saveAllTempsPaletteForDevice(
      deviceId,
      {
        for (final k in _palette)
          if (k != 'chamber' && k != 'set' && k != 'firepot') k,
      },
    );
  }

  Future<void> _editKey(String key, String fallback, Color color) async {
    final locked = key == 'chamber' || key == 'firepot' || key == 'set';
    final look = parseTempsSeriesLook(_seriesColors[key], color);
    final result = await showTempsSeriesEdit(
      context: context,
      title: fallback,
      allowRename: !locked,
      name: locked ? fallback : (_probeNames[key] ?? fallback),
      hint: fallback,
      slots: look.slots,
      graphColor: look.graph,
      alertF: _alerts[key]?.fahrenheit,
      alertOn: _alerts[key]?.on ?? false,
      allowAlert: true,
      singleColor: locked,
      unitsFahrenheit: _state.unitsFahrenheit,
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.reset) {
        _probeNames.remove(key);
        _seriesColors.remove(key);
        _alerts.remove(key);
      } else {
        if (!locked) {
          final clean = result.name.trim();
          if (clean.isEmpty || clean == fallback) {
            _probeNames.remove(key);
          } else {
            _probeNames[key] = clean;
          }
        }
        _seriesColors[key] = encodeTempsSeriesLook(
          result.slots.length == 3
              ? result.slots
              : [...result.slots, null, null, null].take(3).toList(),
          result.graphColor ?? look.graph,
        );
        if (result.alertF == null) {
          _alerts.remove(key);
        } else {
          _alerts[key] = TempsSeriesAlert(
            fahrenheit: result.alertF!,
            on: result.alertOn,
          );
        }
      }
    });
    final deviceId =
        ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    await AppSetupStore.saveInternalProbeNames(deviceId, _probeNames);
    await AppSetupStore.saveTempsSeriesColors(deviceId, _seriesColors);
    await AppSetupStore.saveTempsAlerts(deviceId, _alerts);
  }

  String _menuLabel(String key, String fallback) {
    if (key == 'chamber' || key == 'firepot' || key == 'set') return fallback;
    if (isControllerMeatProbeKey(key)) {
      return internalProbeLabel(key, _probeNames);
    }
    final clean = sanitizeInternalProbeName(_probeNames[key] ?? '');
    return clean ?? fallback;
  }

  String _menuReading(String key) {
    final s = _state;
    double? temp;
    if (key == 'chamber') {
      temp = s.chamberF;
    } else if (key == 'firepot') {
      temp = s.firepotF;
    } else if (key == 'set') {
      temp = s.setpointF;
    } else {
      for (final entry in _catalog(s)) {
        if (historyKeyForCatalogEntry(entry) != key) continue;
        temp = entry.live?.tempF;
        break;
      }
    }
    if (temp == null || !temp.isFinite) return '--';
    return TempUnits.format(temp, s.unitsFahrenheit);
  }

  List<AllTempsPaletteRow> _menuRows() {
    final s = _state;
    final catalog = _catalog(s);
    final includeFirepot = widget.link.viewOnly ? s.firepotTc : true;
    return [
      for (final row in buildAllTempsMenuRows(
        catalog: catalog,
        includeFirepot: includeFirepot,
      ))
        AllTempsPaletteRow(
          key: row.key,
          label: _menuLabel(row.key, row.label),
          catalog: row.catalog,
          source: row.source,
          reading: _menuReading(row.key),
        ),
    ];
  }

  Set<String> _pickerPalette() {
    final out = Set<String>.from(_palette);
    if (_enabled.contains('chamber')) out.add('chamber');
    if (_enabled.contains('set')) out.add('set');
    if (_enabled.contains('firepot')) out.add('firepot');
    return out;
  }

  Set<String> _pickerAlertOn() {
    return {
      for (final entry in _alerts.entries)
        if (entry.value.on &&
            entry.key != 'chamber' &&
            entry.key != 'firepot' &&
            entry.key != 'set')
          entry.key,
      if (widget.link.capabilities.embedded)
        for (var i = 0; i < widget.link.tempsAlertsLive.length && i < 4; i++)
          if (widget.link.tempsAlertsLive[i]) 'local:meat${i + 1}',
    };
  }

  void _setPickerPalette(String key, bool inPalette) {
    setState(() {
      final nextPalette = AllTempsProbeIdentity.withPaletteKey(
        _palette,
        key,
        included: inPalette,
      );
      _palette
        ..clear()
        ..addAll(nextPalette);
      final nextEnabled = AllTempsProbeIdentity.withPaletteKey(
        _enabled,
        key,
        included: inPalette,
      );
      _enabled
        ..clear()
        ..addAll(nextEnabled);
    });
    unawaited(_savePalette());
  }

  Future<void> _editPickerKey(String key) async {
    var fallback = key;
    var base = HaTabletTheme.gold;
    if (key == 'chamber') {
      fallback = 'Chamber';
      base = HaTabletTheme.gold;
    } else if (key == 'firepot') {
      fallback = 'Fire';
      base = HaTabletTheme.fire;
    } else if (key == 'set') {
      fallback = 'Set';
      base = HaTabletTheme.setGray;
    } else if (isControllerMeatProbeKey(key)) {
      fallback = internalProbeLabel(key, const {});
      final ix = controllerMeatProbeSlots.indexWhere((slot) => slot.$1 == key);
      base = _probeFallback[ix >= 0 ? ix % _probeFallback.length : 0];
    } else {
      for (final entry in _catalog(_state)) {
        if (historyKeyForCatalogEntry(entry) != key) continue;
        fallback = entry.label;
        base = entry.color ?? _probeFallback[0];
        break;
      }
    }
    await _editKey(key, fallback, base);
  }

  Future<void> _refreshPickerPortal(
    void Function(void Function()) setLocal,
    void Function(bool busy) setBusy,
  ) async {
    if (!widget.link.capabilities.probeFeed || _demoOn) return;
    setBusy(true);
    setLocal(() {});
    var ok = false;
    try {
      ok = await widget.vpsSync.refreshNow(forceRefresh: true);
    } finally {
      setBusy(false);
      if (mounted) {
        setState(() {});
        setLocal(() {});
      }
    }
    if (!mounted || ok) return;
    if (widget.link.capabilities.embedded && !_haPortalSignedIn) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.link.capabilities.embedded
              ? 'Could not refresh probes from Home Assistant.'
              : 'Could not refresh from the online portal. Sign in under Settings and check the active controller.',
        ),
      ),
    );
  }

  Future<void> _openProbePicker() async {
    var refreshing = false;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'All Temps',
      barrierColor: const Color(0x59000000),
      pageBuilder: (ctx, _, _) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 44, 16, 16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: AllTempsSeriesMenuPanel(
                      rows: _menuRows(),
                      inPalette: _pickerPalette(),
                      alertOn: _pickerAlertOn(),
                      onSetInPalette: (key, inPalette) {
                        _setPickerPalette(key, inPalette);
                        setLocal(() {});
                      },
                      onRenameInternal: (key) {
                        unawaited(_editPickerKey(key).then((_) {
                          if (ctx.mounted) setLocal(() {});
                        }));
                      },
                      onClose: () => Navigator.pop(ctx),
                      onRefresh: _demoOn ||
                              (widget.link.capabilities.embedded &&
                                  !_haPortalSignedIn)
                          ? null
                          : () => unawaited(
                                _refreshPickerPortal(
                                  setLocal,
                                  (busy) => refreshing = busy,
                                ),
                              ),
                      refreshBusy: refreshing,
                      refreshLabel: widget.link.capabilities.embedded
                          ? 'Refresh probes'
                          : 'Refresh from online portal',
                      refreshBusyLabel: widget.link.capabilities.embedded
                          ? 'Refreshing probes...'
                          : 'Refreshing online portal...',
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<List<({String id, String name})>> _hamburgerControllers() async {
    final haList = widget.haControllerList;
    final embedded = widget.link.capabilities.embedded || haList != null;
    if (!embedded) {
      return [
        for (final p in ControllerRegistry.instance.profiles)
          (id: p.deviceId, name: p.displayName ?? p.deviceId),
      ];
    }
    // HA panel: only grills configured in Home Assistant. Saved phone or
    // portal profiles in browser storage are not controllers on this panel.
    try {
      final grills = haList != null ? await haList() : await widget.link.listGrills();
      await ControllerRegistry.instance.retainHaProfiles([
        for (final g in grills)
          g.deviceId.trim().isNotEmpty ? g.deviceId.trim() : g.entryId,
      ]);
      return [
        for (final g in grills)
          (
            id: g.deviceId.trim().isNotEmpty ? g.deviceId.trim() : g.entryId,
            name: g.displayName,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _openMenu() async {
    final controllers = await _hamburgerControllers();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: HaTabletTheme.card,
          title: const Text('Sections'),
          content: SizedBox(
            width: 280,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final item in [
                  (0, 'Control'),
                  (1, 'Temps'),
                  (2, 'Recipes'),
                  (3, 'Settings'),
                  if (widget.link.capabilities.tuningTab) (4, 'Tuning'),
                ])
                  ListTile(
                    title: Text(item.$2),
                    selected: widget.tabIndex == item.$1,
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onSelectTab(item.$1);
                    },
                  ),
                if (controllers.length > 1) ...[
                  const Divider(),
                  const ListTile(title: Text('Controllers')),
                  for (final p in controllers)
                    ListTile(
                      title: Text(p.name),
                      onTap: () {
                        Navigator.pop(ctx);
                        unawaited(
                          widget.onSwitchController?.call(p.id) ??
                              Future.value(),
                        );
                      },
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  PortalRecipe? _activeRecipe(DeviceState s) {
    final id = s.recipeId.trim();
    if (id.isEmpty) return null;
    for (final r in _recipes) {
      if (r.id == id) return r;
    }
    if (_demoOn) {
      for (final r in DemoCook.recipes.recipes) {
        if (r.id == id) return r;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final mode = _optMode ?? (s.go ? s.cookMode : 'Off');
    final offOn = mode == 'Off' || !s.go && _optMode != 'Heat' && _optMode != 'Smoke';
    final heatOn = (mode == 'Heat' && (s.go || _optMode == 'Heat'));
    final smokeOn = (mode == 'Smoke' && (s.go || _optMode == 'Smoke'));
    final shownSet = _optSet ?? s.setpointF;
    final live = widget.link.latestLive;
    final probes = _probeEntries(s);
    final visibleProbes = [
      for (final probe in probes)
        if (AllTempsProbeIdentity.paletteContainsKey(
          _palette,
          historyKeyForCatalogEntry(probe),
        ))
          probe,
    ];
    final pillData = <HaTabletProbePillData>[
      for (var i = 0; i < visibleProbes.length; i++)
        () {
          final e = visibleProbes[i];
          final key = historyKeyForCatalogEntry(e);
          final fallback = e.color ?? _probeFallback[i % _probeFallback.length];
          return HaTabletProbePillData(
            key: key,
            label: _labelFor(e),
            tempF: e.live?.tempF,
            color: _colorFor(key, fallback),
            enabled: _enabled.contains(key),
            alert: _alertFor(key, e.live?.tempF),
          );
        }(),
    ];

    final series = <HaTabletGraphSeries>[
      if (_enabled.contains('chamber'))
        HaTabletGraphSeries(
          id: 'chamber',
          label: 'Chamber',
          history: _historyFor('chamber'),
          color: _colorFor('chamber', HaTabletTheme.gold),
        ),
      if (_enabled.contains('set'))
        HaTabletGraphSeries(
          id: 'set',
          label: 'Set',
          history: _historyFor('set'),
          color: _colorFor('set', HaTabletTheme.setGray),
          dashed: true,
          step: true,
        ),
      if (_enabled.contains('firepot'))
        HaTabletGraphSeries(
          id: 'firepot',
          label: 'Fire',
          history: _historyFor('firepot'),
          color: _colorFor('firepot', HaTabletTheme.fire),
          rightAxis: true,
        ),
      for (final p in pillData)
        if (p.enabled)
          HaTabletGraphSeries(
            id: p.key,
            label: p.label,
            history: _historyFor(p.key),
            color: p.color,
          ),
    ];

    final window = AllTempsTimeWindows.durations[_windowIdx];
    final recipe = haTabletRecipeView(
      state: s,
      demo: _demoOn,
      recipe: _activeRecipe(s),
      remainingS: _shownRemainS,
      skipMask: s.recipeSkipMask,
    );
    final cookSeconds = s.cookRunS;
    final name = s.smokerDisplayName.trim().isNotEmpty
        ? s.smokerDisplayName.trim()
        : (widget.demo.running ? widget.demo.controllerName : 'Chain Smoker');

    return ColoredBox(
      color: HaTabletTheme.bg,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HaTabletLeftPanel(
              smokerName: name,
              connected: haTabletConnected(s, demo: _demoOn),
              offOn: offOn && !heatOn && !smokeOn,
              heatOn: heatOn,
              smokeOn: smokeOn,
              controlsEnabled: _controlsEnabled,
              chamberF: s.chamberF,
              firepotF: s.firepotF,
              setpointF: shownSet,
              unitsFahrenheit: s.unitsFahrenheit,
              fanOn: s.fanOn,
              augerOn: s.augerOn || s.primeActive,
              ignOn: s.hotrodOn,
              cloudOn: s.portalCloudUp || s.cloudConnected,
              bleOn: s.bleLinkUp || s.grillBlePaired == true,
              wifiOn: s.grillWifiStaUp == true || s.lanLinkUp,
              pelletPct: s.pelletPct,
              recipeLine: haTabletRecipeModeLine(s, demo: _demoOn),
              tabIndex: widget.tabIndex,
              showTuning: false,
              onOff: _tapOff,
              onHeat: () => _tapMode('Heat'),
              onSmoke: () => _tapMode('Smoke'),
              onMinus: () => _nudgeSet(-1),
              onPlus: () => _nudgeSet(1),
              onSelectTab: widget.onSelectTab,
              smokePill: _optPill ??
                  Cs1PotEntities.smokePillForPLevel(s.pLevel),
              onSmokePill: (pill) => unawaited(_tapSmokePill(pill)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: widget.tabIndex == 0
                  ? HaTabletControlView(
                      cookSeconds: cookSeconds,
                      cookTarget: haTabletRecipeTarget(s, demo: _demoOn),
                      igniterOn: s.hotrodOn,
                      augerLabel: () {
                        final pct = haTabletAugerPercent(
                          live,
                          augerOn: s.augerOn,
                        );
                        return pct == null ? (s.augerOn ? 'ON' : 'OFF') : '$pct%';
                      }(),
                      fanOn: s.fanOn,
                      firepotStatus: haTabletFirepotStatus(
                        go: s.go,
                        firepotF: s.firepotF,
                        hotrodOn: s.hotrodOn,
                        firepotSensorError: s.firepotSensorError,
                        live: live,
                      ),
                      probes: pillData,
                      chamberOn: _enabled.contains('chamber'),
                      setOn: _enabled.contains('set'),
                      fireOn: _enabled.contains('firepot'),
                      chamberAlert: _alertFor('chamber', s.chamberF),
                      setAlert: _alertFor('set', s.setpointF),
                      fireAlert: _alertFor('firepot', s.firepotF),
                      series: series,
                      window: window,
                      elapsedOrigin: _demoOn ? widget.demo.cookStartedAt : null,
                      recipe: recipe,
                      pushAlertsOn: _pushAlertsOn,
                      unitsFahrenheit: s.unitsFahrenheit,
                      onAddProbe: _openProbePicker,
                      onMenu: _openMenu,
                      onToggleProbe: _toggleKey,
                      onHoldProbe: (key) {
                        final match = pillData.where((p) => p.key == key);
                        if (match.isEmpty) return;
                        unawaited(
                          _editKey(key, match.first.label, match.first.color),
                        );
                      },
                      onToggleChamber: () => _toggleKey('chamber'),
                      onToggleSet: () => _toggleKey('set'),
                      onToggleFire: () => _toggleKey('firepot'),
                      onHoldChamber: () => unawaited(
                        _editKey('chamber', 'Chamber', HaTabletTheme.gold),
                      ),
                      onHoldSet: () => unawaited(
                        _editKey('set', 'Set', HaTabletTheme.setGray),
                      ),
                      onHoldFire: () => unawaited(
                        _editKey('firepot', 'Fire', HaTabletTheme.fire),
                      ),
                      onWindow: (i) => setState(() => _windowIdx = i),
                      onOpenRecipes: () => widget.onSelectTab(2),
                      onOpenAlerts: () => widget.onSelectTab(3),
                      onSkipStep: _canSkipRecipeStep(s)
                          ? (index) => unawaited(_askSkipStep(index))
                          : null,
                    )
                  : Column(
                      children: [
                        SizedBox(
                          height: 44,
                          child: Row(
                            children: [
                              const Spacer(),
                              IconButton(
                                onPressed: _openMenu,
                                icon: const Icon(
                                  Icons.menu,
                                  color: HaTabletTheme.fg,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(child: widget.section),
                        if (_cmdError != null)
                          Text(
                            _cmdError!,
                            style: const TextStyle(color: HaTabletTheme.fire),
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
