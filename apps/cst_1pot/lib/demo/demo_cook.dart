import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/device_state.dart';
import '../models/esphome_entities.dart';
import '../models/live_probes.dart';
import '../portal_api.dart';
import '../recipe_form.dart';
import '../temp_history.dart';

class AugerSeg {
  AugerSeg({required this.start, required this.on, this.end});

  DateTime start;
  DateTime? end;
  final bool on;
}

class _DemoProbeDef {
  const _DemoProbeDef({
    required this.id,
    required this.label,
    required this.colorHex,
    this.deltaF = 0,
    this.endDeltaF = 0,
    this.lagSec = 0,
  });

  final String id;
  final String label;
  final String colorHex;

  /// Degrees off the point curve once the brisket is hot.
  final double deltaF;

  /// Degrees off the point at the finish. The point itself lands on 206 F.
  final double endDeltaF;

  /// Thicker meat trails the point. Fades out across the post-stall climb.
  final int lagSec;
}

/// Phone-only 18 hour brisket. The point reaches 165 F, stalls, then the
/// chamber goes to 275 F and the point finishes at 206 F. The flat runs
/// hotter than the tip. The pit setpoint stays on the arc until the user drags it.
class DemoCook extends ChangeNotifier {
  bool running = false;
  DeviceState state = DeviceState.empty;

  final TempHistory chamberHist = TempHistory(maxSamples: 1200);
  final TempHistory errorHist = TempHistory(maxSamples: 1200);
  final TempHistory firepotHist = TempHistory(maxSamples: 1200);
  final TempHistory setpointHist = TempHistory(maxSamples: 1200);
  final Map<String, TempHistory> probeHist = {};
  final List<AugerSeg> augerSegs = [];

  Timer? _timer;
  Timer? _primeTimer;

  /// Bumped when a simulated recipe notification should show.
  final ValueNotifier<int> recipeAlertSeq = ValueNotifier(0);
  String recipeAlertText = '';

  /// Cook seconds into a demo recipe playback. Null when none is running.
  int? _playCookT;

  /// Left edge of a recipe graph, so the axis starts at lighting.
  DateTime? _playT0;

  String? _playId;
  int _playStep = 0;
  bool _playPaused = false;

  /// Lighting is long enough to see, then two hours of smoke and two of heat.
  static const int _chickenLightCook = 25 * 60;
  static const int _chickenSmokeCook = 2 * 3600;
  static const int _chickenHeatCook = 2 * 3600;
  static const int _chickenTotalCook =
      _chickenLightCook + _chickenSmokeCook + _chickenHeatCook;

  /// The whole cook draws in about this many wall-clock seconds.
  static const int _chickenWallSec = 36;
  static const int _chickenStep = _chickenTotalCook ~/ _chickenWallSec;

  static const int _porkLightCook = 25 * 60;
  static const int _porkSmokeCook = 3 * 3600;
  static const int _porkTotalCook = _porkLightCook + _porkSmokeCook;
  static const int _porkWallSec = 28;
  static const int _porkStep = _porkTotalCook ~/ _porkWallSec;

  static const int _brisketWallSec = 42;
  static const int _brisketStep = _cookDurationSec ~/ _brisketWallSec;
  static const int _brisketHoldEnd = 15 * 3600;

  int _simSec = 0;
  String _cookMode = 'Heat';
  String _pLevel = 'P2';

  int _cooldownT = 0;
  int _livePhase = 0;
  bool _auger = false;

  final Map<String, num> _tuningNums = {
    'pid_pb': 42,
    'pid_ti': 180,
    'pid_td': 8,
    'pid_tau': 120,
    'pid_theta': 12,
    'pid_center_factor': 1.0,
    'pid_stable_window_f': 5,
    'heat_min_on_s': 2,
    'heat_max_off_s': 18,
  };

  int _meaterBatteryPct = 87;

  /// Null until the arc, +/- wheel, or Smoke default changes the pit set.
  double? _userSetpoint;
  bool? _fanOverride;
  bool? _augerOverride;
  bool? _hotrodOverride;

  /// Wall clock of simulated t = 18 h. Shifted so the cook stays on screen.
  DateTime? _origin;

  static const controllerNames = <String>[
    'BBQ Master deck #1',
    'BBQ Master Deck #2',
    'BBQ Master COM200',
  ];

  static const demoDeviceIds = <String>[
    'demo-bbq-deck-1',
    'demo-bbq-deck-2',
    'demo-bbq-com200',
  ];

  int _controllerIndex = 0;

  /// Website demo sets one fixed smoker name. Null (phone app) keeps the
  /// BBQ Master demo controllers.
  String? displayNameOverride;

  String get controllerName =>
      displayNameOverride ?? controllerNames[_controllerIndex];

  void selectDemoController(String deviceId) {
    final i = demoDeviceIds.indexOf(deviceId);
    if (i < 0 || i == _controllerIndex) return;
    _controllerIndex = i;
    if (running) {
      state = state.copyWith(smokerDisplayName: controllerName);
      notifyListeners();
    }
  }

  static const _demoHost = 'chainsmoker1pot-demo.local';
  static const _demoIp = '192.168.1.50';
  static const _demoSsid = 'HomeWiFi';

  /// Lighting and the climb to 165 F, a short stall, then 275 F to the finish.
  static const cookDuration = Duration(hours: 18);
  static const int _cookDurationSec = 18 * 3600;
  static const int _histStepSec = 60;

  static const int _dump1End = 45;
  static const int _gapEnd = _dump1End + 200;
  static const int _dump2End = _gapEnd + 20;
  static const int _waitLitEnd = _dump2End + 165;
  static const int _keepFireEnd = _waitLitEnd + 90;

  /// Point hits 165 F. It stays there 90 minutes, then the chamber rises.
  static const int _hit165 = 13 * 3600 + 30 * 60;
  static const int _stallEnd = 15 * 3600;
  static const int _pitBumpEnd = _stallEnd + 45 * 60;

  /// Matches [SetTempWheel] so a drag around the arc lands on a real step.
  static const double _minSetF = 140;
  static const double _maxSetF = 450;

  static const meatHistoryKey = 'local:meat1';

  static const probeHistoryKeys = <String>[
    meatHistoryKey,
    'local:meat2',
    'local:meat3',
    'local:meat4',
  ];

  /// ThermoWorks RFX cloud probes (portal provider `thermoworks`).
  static const remoteHistoryKeys = <String>[
    'cloud:remote-black',
    'cloud:remote-orange',
    'cloud:remote-red',
    'cloud:remote-white',
    'cloud:meater-demo',
  ];

  static List<String> get cloudProbeHistoryKeys => remoteHistoryKeys;

  /// Jack probes. Point is the cook curve. Flat runs hotter. Tip runs cooler.
  static const _demoProbes = [
    _DemoProbeDef(id: 'meat1', label: 'Point', colorHex: '#22D3EE'),
    _DemoProbeDef(
      id: 'meat2',
      label: 'Flat',
      colorHex: '#3B82F6',
      deltaF: 12,
      endDeltaF: 4,
    ),
    _DemoProbeDef(
      id: 'meat3',
      label: 'Tip',
      colorHex: '#A78BFA',
      deltaF: -10,
      endDeltaF: -4,
      lagSec: 25 * 60,
    ),
    _DemoProbeDef(
      id: 'meat4',
      label: 'Center',
      colorHex: '#A1A1AA',
      deltaF: 4,
      endDeltaF: 1,
      lagSec: 10 * 60,
    ),
  ];

  /// ThermoWorks RFX probes in the point, the flat, and the tip.
  static const _demoRemoteProbes = [
    _DemoProbeDef(
      id: 'tw-meat-black',
      label: 'RFX Point',
      colorHex: '#D6D3D1',
      deltaF: 1,
      endDeltaF: 1,
      lagSec: 6 * 60,
    ),
    _DemoProbeDef(
      id: 'tw-meat-orange',
      label: 'RFX Flat',
      colorHex: '#F97316',
      deltaF: 11,
      endDeltaF: 3,
    ),
    _DemoProbeDef(
      id: 'tw-meat-red',
      label: 'RFX Tip',
      colorHex: '#EF4444',
      deltaF: -9,
      endDeltaF: -3,
      lagSec: 30 * 60,
    ),
  ];

  /// One Meater block: internal follows the meat, ambient sits above it.
  static const _demoMeater = _DemoProbeDef(
    id: 'meater-demo',
    label: 'Meater',
    colorHex: '#818CF8',
    deltaF: 2,
  );

  static const _brisketSteps = <Map<String, dynamic>>[
    {
      'action': 'notify',
      'message': 'Recipe Brisket on {smokername} is starting up.',
      'notify_app': true,
    },
    {
      'action': 'heat',
      'setpoint_f': 225,
      'until': {'duration_min': 900, 'duration_s': 54000},
    },
    {
      'action': 'heat',
      'setpoint_f': 275,
      'until': {
        'kind': 'probe',
        'index': 1,
        'temp_f': 206,
        'probe': {'index': 1, 'temp_f': 206},
      },
    },
    {
      'action': 'off',
      'until': {'kind': 'immediate'},
    },
  ];

  static const _porkSteps = <Map<String, dynamic>>[
    {
      'action': 'notify',
      'message': 'Recipe Pork shoulder on {smokername} is starting up.',
      'notify_app': true,
    },
    {
      'action': 'smoke',
      'p_index': 2,
      'smoke_level': '3',
      'until': {
        'kind': 'probe',
        'index': 2,
        'temp_f': 195,
        'probe': {'index': 2, 'temp_f': 195},
      },
    },
    {
      'action': 'off',
      'until': {'kind': 'immediate'},
    },
  ];

  static const _chickenSteps = <Map<String, dynamic>>[
    {
      'action': 'notify',
      'message': 'Recipe Chicken on {smokername} is starting up.',
      'notify_app': true,
    },
    {
      'action': 'smoke',
      'p_index': 2,
      'smoke_level': '3',
      'until': {'duration_min': 120, 'duration_s': 7200, 'hours': 2},
    },
    {
      'action': 'notify',
      'message': 'Smoke is finished and heat is starting.',
      'notify_app': true,
    },
    {
      'action': 'heat',
      'setpoint_f': 325,
      'until': {
        'kind': 'probe',
        'index': 1,
        'temp_f': 155,
        'probe': {'index': 1, 'temp_f': 155},
      },
    },
    {
      'action': 'off',
      'until': {'kind': 'immediate'},
    },
  ];

  static List<String> _linesFor(List<Map<String, dynamic>> steps) {
    return [for (final step in steps) plainStepLine(_formFromStored(step))];
  }

  static Map<String, dynamic> _formFromStored(Map<String, dynamic> step) {
    final action = step['action']?.toString() ?? '';
    if (action == 'off') return {'action': 'off', 'until_kind': 'immediate'};
    if (action == 'notify') {
      return {
        'action': 'notify',
        'message': step['message'] ?? '',
        'wait_user': step['wait_user'] == true,
      };
    }
    final until = step['until'];
    final form = <String, dynamic>{
      'action': action,
      'setpoint_f': step['setpoint_f'] ?? 225,
      'smoke_level': _smokeLevelLabel(step),
      'wait_target': step['wait_target'] == true,
    };
    if (until is Map) {
      final probe = until['probe'];
      if (until['kind'] == 'probe' || probe is Map) {
        final p = probe is Map ? probe : until;
        form['until_kind'] = 'probe';
        form['probe_index'] = p['index'];
        form['probe_temp_f'] = p['temp_f'];
      } else if (until['duration_s'] is num || until['duration_min'] is num) {
        final sec = until['duration_s'] is num
            ? (until['duration_s'] as num).round()
            : ((until['duration_min'] as num) * 60).round();
        form['until_kind'] = 'duration_min';
        form['duration_h'] = sec ~/ 3600;
        form['duration_m'] = (sec % 3600) ~/ 60;
        form['duration_s'] = sec % 60;
      }
    }
    return form;
  }

  static String _smokeLevelLabel(Map<String, dynamic> step) {
    final raw = step['smoke_level']?.toString() ?? '';
    if (raw == 'Adaptive') return 'Adaptive';
    if (raw.startsWith('P') && raw.length == 2) {
      final n = int.tryParse(raw.substring(1));
      if (n != null) return '${n + 1}';
    }
    if (raw.isNotEmpty) return raw;
    if (step['p_index'] is num) {
      return '${(step['p_index'] as num).round() + 1}';
    }
    return '3';
  }

  /// View-only account recipes, same shape as the portal list.
  static final recipes = PortalRecipeList.ready([
    PortalRecipe(
      id: 'demo-brisket',
      name: 'Brisket',
      lines: _linesFor(_brisketSteps),
      steps: _brisketSteps,
    ),
    PortalRecipe(
      id: 'demo-pork',
      name: 'Pork shoulder',
      lines: _linesFor(_porkSteps),
      steps: _porkSteps,
    ),
    PortalRecipe(
      id: 'demo-chicken',
      name: 'Chicken',
      lines: _linesFor(_chickenSteps),
      steps: _chickenSteps,
    ),
  ]);

  static PortalRecipe? recipeById(String id) {
    for (final recipe in recipes.recipes) {
      if (recipe.id == id) return recipe;
    }
    return null;
  }

  TempHistory get meatHist => probeHistFor(meatHistoryKey);

  /// Span the Control graph opens on. A recipe cook uses its own length.
  Duration get graphWindow {
    if (_playT0 == null) return cookDuration;
    return Duration(seconds: _playTotalCook);
  }

  int get _playTotalCook {
    switch (_playId) {
      case 'demo-chicken':
        return _chickenTotalCook;
      case 'demo-pork':
        return _porkTotalCook;
      case 'demo-brisket':
        return _cookDurationSec;
      default:
        return _cookDurationSec;
    }
  }

  int get _playAdvance {
    switch (_playId) {
      case 'demo-chicken':
        return _chickenStep;
      case 'demo-pork':
        return _porkStep;
      case 'demo-brisket':
        return _brisketStep;
      default:
        return 1;
    }
  }

  /// Start of the cook on the wall clock (left edge of the full graph).
  DateTime? get cookStartedAt {
    final play = _playT0;
    if (play != null) return play;
    final origin = _origin;
    if (origin == null) return null;
    return origin.subtract(const Duration(seconds: _cookDurationSec));
  }

  TempHistory probeHistFor(String historyKey) {
    return probeHist.putIfAbsent(
      historyKey,
      () => TempHistory(maxSamples: 1200),
    );
  }

  void start({double setpointF = 225, DeviceState? mirror}) {
    // The 18 h cook has its own pit set. [setpointF] is the live controller
    // value when demo is switched on; the arc starts on the cook curve.
    stop();
    assert(setpointF.isFinite);
    running = true;
    _clearPlay();
    _simSec = _cookDurationSec;
    _userSetpoint = null;
    _fanOverride = null;
    _augerOverride = null;
    _hotrodOverride = null;
    _cookMode = 'Heat';
    _pLevel = 'P2';
    _cooldownT = 0;
    chamberHist.clear();
    errorHist.clear();
    firepotHist.clear();
    setpointHist.clear();
    probeHist.clear();
    augerSegs.clear();
    _auger = false;
    _origin = DateTime.now();

    final seed = mirror ?? DeviceState.empty;
    _prefillHistoryAndAuger();

    final snap = _snapshot(_simSec);
    state = _chrome(
      seed.copyWith(
        go: true,
        cookMode: _cookMode,
        pLevel: _pLevel,
        setpointF: _displaySetpoint,
        cookRunS: _cookDurationSec,
        chamberF: snap.chamber,
        firepotF: snap.firepot,
        firepotTc: true,
        pelletPct: snap.pellet,
        fanOn: true,
        augerOn: snap.augerOn,
        hotrodOn: snap.hotrod,
        statusMsg: snap.status,
        primeActive: false,
      ),
    );
    _syncProbes(_simSec);
    _syncPelletDistance();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    notifyListeners();
  }

  void _prefillHistoryAndAuger() {
    for (var s = 0; s <= _cookDurationSec; s += _histStepSec) {
      final snap = _snapshot(s);
      _recordHistoryAt(s, snap);
      _applyAuger(snap.augerOn, at: _wallAt(s));
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _primeTimer?.cancel();
    _primeTimer = null;
    if (_auger) _applyAuger(false);
    running = false;
    _clearPlay();
    _userSetpoint = null;
    _fanOverride = null;
    _augerOverride = null;
    _hotrodOverride = null;
    _origin = null;
    state = DeviceState.empty;
    notifyListeners();
  }

  void adjustSetpoint(double delta) {
    if (!running) return;
    setSetpoint(_displaySetpoint + delta);
  }

  void setSetpoint(double value) {
    if (!running) return;
    final next = ((value / 5).round() * 5.0).clamp(_minSetF, _maxSetF);
    _userSetpoint = next;
    state = state.copyWith(setpointF: next);
    notifyListeners();
  }

  void powerOff() {
    if (!running) return;
    final cancelRecipe = _playCookT != null || state.recipeStatus == 'running';
    _clearPlay(keepGraph: _playT0 != null);
    _primeTimer?.cancel();
    _primeTimer = null;
    _fanOverride = null;
    _augerOverride = null;
    _hotrodOverride = null;
    _applyAuger(false);
    _cooldownT = 0;
    state = state.copyWith(
      go: false,
      cookMode: _cookMode,
      augerOn: false,
      hotrodOn: false,
      manualAugerHold: false,
      manualHotrodHold: false,
      primeActive: false,
      statusMsg: 'Stopping...',
      fanOn: true,
      recipeStatus: cancelRecipe ? '' : state.recipeStatus,
      recipeId: cancelRecipe ? '' : state.recipeId,
    );
    notifyListeners();
  }

  /// Load a demo recipe without starting it. The Recipes page shows Start.
  void loadRecipe(PortalRecipe recipe) {
    if (!running) return;
    if (state.recipeId == recipe.id &&
        (state.recipeStatus == 'running' || state.recipeStatus == 'done')) {
      notifyListeners();
      return;
    }
    _clearPlay();
    state = state.copyWith(
      recipeId: recipe.id,
      recipeWaitingName: recipe.name,
      recipeStatus: 'waiting',
      recipeWaiting: true,
      recipeStep: 0,
      recipeStepCount: recipe.lines.length,
      recipeRemainingS: -1,
      recipeWaitTemp: false,
      recipeSuspended: false,
    );
    notifyListeners();
  }

  /// Start one of the listed demo cooks and mark recipe mode running.
  void startRecipe(PortalRecipe recipe) {
    if (!running) return;
    _clearPlay();
    _primeTimer?.cancel();
    _primeTimer = null;
    _cooldownT = 0;
    _playPaused = false;
    if (recipe.id == 'demo-chicken') {
      _beginChicken();
      notifyListeners();
      return;
    }
    if (recipe.id == 'demo-pork') {
      _beginPork();
      notifyListeners();
      return;
    }
    if (recipe.id == 'demo-brisket') {
      _beginBrisket();
      notifyListeners();
      return;
    }
  }

  void suspendRecipe() {
    if (!running || _playCookT == null) return;
    _playPaused = true;
    state = state.copyWith(recipeSuspended: true);
    notifyListeners();
  }

  void resumeRecipe() {
    if (!running || _playCookT == null) return;
    _playPaused = false;
    state = state.copyWith(recipeSuspended: false);
    notifyListeners();
  }

  void skipRecipe() {
    if (!running || _playCookT == null || _playPaused) return;
    _finishPlayStep();
    notifyListeners();
  }

  void cancelRecipe() {
    if (!running) return;
    powerOff();
  }

  void _clearPlay({bool keepGraph = false}) {
    _playCookT = null;
    if (!keepGraph) {
      _playT0 = null;
      _playId = null;
    }
    _playStep = 0;
    _playPaused = false;
  }

  void _postRecipeAlert(String text) {
    recipeAlertText = text;
    recipeAlertSeq.value = recipeAlertSeq.value + 1;
  }

  void _beginPlayGraph(String id, int totalCook) {
    _clearPlayGraph();
    _playId = id;
    _playT0 = DateTime.now().subtract(Duration(seconds: totalCook));
    _playCookT = 0;
    _playStep = 0;
    _userSetpoint = null;
  }

  void _beginChicken() {
    _beginPlayGraph('demo-chicken', _chickenTotalCook);
    _postRecipeAlert('Recipe Chicken on $controllerName is starting up.');
    _pushPlay(0);
    _applyPlayLive(0);
  }

  void _beginPork() {
    _beginPlayGraph('demo-pork', _porkTotalCook);
    _postRecipeAlert('Recipe Pork shoulder on $controllerName is starting up.');
    _pushPlay(0);
    _applyPlayLive(0);
  }

  void _beginBrisket() {
    _beginPlayGraph('demo-brisket', _cookDurationSec);
    _postRecipeAlert('Recipe Brisket on $controllerName is starting up.');
    _pushPlay(0);
    _applyPlayLive(0);
  }

  void _clearPlayGraph() {
    chamberHist.clear();
    errorHist.clear();
    firepotHist.clear();
    setpointHist.clear();
    for (final h in probeHist.values) {
      h.clear();
    }
    augerSegs.clear();
    _auger = false;
  }

  _PlayFrame _playFrame(int cookT) {
    switch (_playId) {
      case 'demo-pork':
        return _porkFrame(cookT);
      case 'demo-brisket':
        return _brisketFrame(cookT);
      default:
        return _chickenFrame(cookT);
    }
  }

  _PlayFrame _chickenFrame(int cookT) {
    final t = cookT.clamp(0, _chickenTotalCook);
    final smokeEnd = _chickenLightCook + _chickenSmokeCook;
    if (t <= 0) {
      final snap = _snapshot(0);
      return _PlayFrame(
        chamber: snap.chamber,
        firepot: snap.firepot,
        probe: 42,
        probe2: 44,
        setpoint: 225,
        status: 'Lighting',
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: snap.hotrod,
        auger: snap.augerOn,
        step: 0,
        waitTemp: false,
        remainingS: -1,
      );
    }
    if (t < _chickenLightCook) {
      final u = t / _chickenLightCook;
      final real = (u * (_keepFireEnd - 1)).round();
      final snap = _snapshot(real);
      return _PlayFrame(
        chamber: snap.chamber,
        firepot: snap.firepot,
        probe: 42 + 6 * u,
        probe2: 44 + 6 * u,
        setpoint: 225,
        status: 'Lighting',
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: snap.hotrod,
        auger: snap.augerOn,
        step: 1,
        waitTemp: false,
        remainingS: _wallRemain(smokeEnd - t, _chickenStep),
      );
    }
    if (t < smokeEnd) {
      final u = (t - _chickenLightCook) / _chickenSmokeCook;
      final e = _ease(u);
      final chamber = _chickenSmokeChamber(t);
      return _PlayFrame(
        chamber: chamber,
        firepot: 330 + 20 * math.sin(t / 180),
        probe: 48 + (110 - 48) * e,
        probe2: 50 + (118 - 50) * e,
        setpoint: 225,
        status: 'Smoking',
        mode: 'Smoke',
        pLevel: 'P2',
        hotrod: false,
        auger: _smokeAugerOn(t),
        step: 1,
        waitTemp: false,
        remainingS: _wallRemain(smokeEnd - t, _chickenStep),
      );
    }
    if (t < smokeEnd + _chickenStep) {
      final from = _chickenSmokeChamber(smokeEnd);
      return _PlayFrame(
        chamber: from,
        firepot: 350,
        probe: 110,
        probe2: 118,
        setpoint: 325,
        status: 'Heating',
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: false,
        auger: true,
        step: 2,
        waitTemp: false,
        remainingS: -1,
      );
    }
    // Setpoint steps up. The pit climbs to it, then holds for the rest of the cook.
    final u = ((t - smokeEnd) / _chickenHeatCook).clamp(0.0, 1.0);
    final e = _ease(u);
    const approach = 0.6;
    final from = _chickenSmokeChamber(smokeEnd);
    final chamber = u < approach
        ? from + (325 - from) * _ease(u / approach)
        : 325 + math.sin(t / 500) * 1.5;
    return _PlayFrame(
      chamber: chamber,
      firepot: 360 + 15 * math.sin(t / 140),
      probe: 110 + (155 - 110) * e,
      probe2: 118 + (162 - 118) * e,
      setpoint: 325,
      status: 'Heating',
      mode: 'Heat',
      pLevel: 'P2',
      hotrod: false,
      auger: _pidAugerOn(t, chamber, 325),
      step: 3,
      waitTemp: true,
      remainingS: -1,
    );
  }

  _PlayFrame _porkFrame(int cookT) {
    final t = cookT.clamp(0, _porkTotalCook);
    if (t <= 0) {
      final snap = _snapshot(0);
      return _PlayFrame(
        chamber: snap.chamber,
        firepot: snap.firepot,
        probe: 42,
        probe2: 44,
        setpoint: 225,
        status: 'Lighting',
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: snap.hotrod,
        auger: snap.augerOn,
        step: 0,
        waitTemp: false,
        remainingS: -1,
      );
    }
    if (t < _porkLightCook) {
      final u = t / _porkLightCook;
      final real = (u * (_keepFireEnd - 1)).round();
      final snap = _snapshot(real);
      return _PlayFrame(
        chamber: snap.chamber,
        firepot: snap.firepot,
        probe: 42 + 8 * u,
        probe2: 44 + 10 * u,
        setpoint: 225,
        status: 'Lighting',
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: snap.hotrod,
        auger: snap.augerOn,
        step: 1,
        waitTemp: true,
        remainingS: -1,
      );
    }
    final u = ((t - _porkLightCook) / _porkSmokeCook).clamp(0.0, 1.0);
    final e = _ease(u);
    final chamber = 150 + 10 * math.sin(2 * math.pi * (t - _porkLightCook) / (10 * 60));
    return _PlayFrame(
      chamber: chamber,
      firepot: 330 + 18 * math.sin(t / 160),
      probe: 50 + (188 - 50) * e,
      probe2: 54 + (195 - 54) * e,
      setpoint: 225,
      status: 'Smoking',
      mode: 'Smoke',
      pLevel: 'P2',
      hotrod: false,
      auger: _smokeAugerOn(t),
      step: 1,
      waitTemp: true,
      remainingS: -1,
    );
  }

  _PlayFrame _brisketFrame(int cookT) {
    final t = cookT.clamp(0, _cookDurationSec);
    final snap = _snapshot(t);
    final point = _probeTemp(t, 0);
    final flat = _probeTemp(t, 1);
    if (t <= 0) {
      return _PlayFrame(
        chamber: snap.chamber,
        firepot: snap.firepot,
        probe: point,
        probe2: flat,
        setpoint: 225,
        status: snap.status,
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: snap.hotrod,
        auger: snap.augerOn,
        step: 0,
        waitTemp: false,
        remainingS: -1,
      );
    }
    if (t < _brisketHoldEnd) {
      return _PlayFrame(
        chamber: snap.chamber,
        firepot: snap.firepot,
        probe: point,
        probe2: flat,
        setpoint: 225,
        status: snap.status,
        mode: 'Heat',
        pLevel: 'P2',
        hotrod: snap.hotrod,
        auger: snap.augerOn,
        step: 1,
        waitTemp: false,
        remainingS: _wallRemain(_brisketHoldEnd - t, _brisketStep),
      );
    }
    return _PlayFrame(
      chamber: snap.chamber,
      firepot: snap.firepot,
      probe: point,
      probe2: flat,
      setpoint: 275,
      status: 'Heating',
      mode: 'Heat',
      pLevel: 'P2',
      hotrod: false,
      auger: snap.augerOn,
      step: 2,
      waitTemp: true,
      remainingS: -1,
    );
  }

  int _wallRemain(int cookLeft, int cookPerWall) {
    if (cookLeft <= 0 || cookPerWall <= 0) return 0;
    return (cookLeft / cookPerWall).ceil();
  }

  /// Smoke pit swings between 140 F and 160 F about every 10 minutes.
  double _chickenSmokeChamber(int t) {
    final elapsed = t - _chickenLightCook;
    const period = 10 * 60;
    final wave = 150 + 10 * math.sin(2 * math.pi * elapsed / period);
    const settle = 3 * 60;
    if (elapsed >= settle) return wave;
    final from = _snapshot(_keepFireEnd - 1).chamber;
    return from + (wave - from) * _ease(elapsed / settle);
  }

  void _pushPlay(int cookT) {
    final start = _playT0;
    if (start == null) return;
    final f = _playFrame(cookT);
    final at = start.add(Duration(seconds: cookT));
    chamberHist.push(f.chamber, force: true, at: at);
    firepotHist.push(f.firepot, force: true, at: at);
    setpointHist.push(f.setpoint, force: true, at: at);
    errorHist.push(f.chamber - f.setpoint, force: true, at: at);
    probeHistFor(meatHistoryKey).push(f.probe, force: true, at: at);
    probeHistFor('local:meat2').push(f.probe2, force: true, at: at);
    _applyAuger(f.auger, at: at);
  }

  void _applyPlayLive(int cookT) {
    final f = _playFrame(cookT);
    final recipe = recipeById(_playId ?? '');
    _cookMode = f.mode;
    _pLevel = f.pLevel;
    _userSetpoint = f.mode == 'Heat' ? f.setpoint : null;
    _playStep = f.step;
    state = state.copyWith(
      go: true,
      cookMode: f.mode,
      pLevel: f.pLevel,
      setpointF: f.setpoint,
      chamberF: f.chamber,
      firepotF: f.firepot,
      statusMsg: f.status,
      fanOn: true,
      augerOn: f.auger,
      hotrodOn: f.hotrod,
      recipeId: recipe?.id ?? _playId ?? '',
      recipeWaitingName: recipe?.name ?? '',
      recipeStatus: 'running',
      recipeWaiting: false,
      recipeStep: f.step,
      recipeStepCount: recipe?.lines.length ?? 0,
      recipeRemainingS: f.remainingS,
      recipeWaitTemp: f.waitTemp,
      recipeSuspended: _playPaused,
    );
    _syncProbes(_playId == 'demo-brisket' ? cookT : _simSec);
    _setPlayProbes(f.probe, f.probe2);
  }

  void _setPlayProbes(double point, double flat) {
    final cur = state.probesLocal.probes;
    if (cur.isEmpty) return;
    state = state.copyWith(
      probesLocal: ProbesLocalMqtt(
        probes: [
          for (var i = 0; i < cur.length; i++)
            i == 0
                ? LiveProbeReading(
                    id: cur[i].id,
                    label: cur[i].label,
                    tempF: point,
                    colorHex: cur[i].colorHex,
                  )
                : i == 1
                    ? LiveProbeReading(
                        id: cur[i].id,
                        label: cur[i].label,
                        tempF: flat,
                        colorHex: cur[i].colorHex,
                      )
                    : cur[i],
        ],
      ),
    );
  }

  void _finishPlayStep() {
    final recipe = recipeById(_playId ?? '');
    if (recipe == null) return;
    final last = recipe.lines.length - 1;
    if (_playStep >= last) {
      _completePlay();
      return;
    }
    final next = _playStep + 1;
    if (next >= last) {
      _completePlay();
      return;
    }
    _playStep = next;
    final cookT = _cookTForStep(next);
    _playCookT = cookT;
    _applyPlayLive(cookT);
  }

  int _cookTForStep(int step) {
    switch (_playId) {
      case 'demo-chicken':
        if (step <= 0) return 0;
        if (step == 1) return 1;
        if (step == 2) return _chickenLightCook + _chickenSmokeCook;
        if (step == 3) return _chickenLightCook + _chickenSmokeCook + _chickenStep;
        return _chickenTotalCook;
      case 'demo-pork':
        if (step <= 0) return 0;
        if (step == 1) return 1;
        return _porkTotalCook;
      case 'demo-brisket':
        if (step <= 0) return 0;
        if (step == 1) return 1;
        if (step == 2) return _brisketHoldEnd;
        return _cookDurationSec;
      default:
        return _playCookT ?? 0;
    }
  }

  void _completePlay() {
    final id = _playId;
    final recipe = recipeById(id ?? '');
    final last = (recipe?.lines.length ?? 1) - 1;
    if (id == 'demo-chicken') {
      _postRecipeAlert('Probe 1 reached 155 F.');
      _setPlayProbes(155, 162);
    } else if (id == 'demo-pork') {
      _postRecipeAlert('Probe 2 reached 195 F.');
      _setPlayProbes(188, 195);
    } else if (id == 'demo-brisket') {
      _postRecipeAlert('Probe 1 reached 206 F.');
      _setPlayProbes(206, 210);
    }
    state = state.copyWith(
      recipeStatus: 'done',
      recipeStep: last < 0 ? 0 : last,
      recipeWaitTemp: false,
      recipeRemainingS: -1,
    );
    _clearPlay(keepGraph: true);
    powerOff();
  }

  void _advancePlay() {
    if (_playPaused) {
      _applyPlayLive(_playCookT ?? 0);
      return;
    }
    final prev = _playCookT ?? 0;
    var next = prev + _playAdvance;
    final total = _playTotalCook;
    if (next > total) next = total;
    if (_playId == 'demo-chicken') {
      final smokeEnd = _chickenLightCook + _chickenSmokeCook;
      if (prev < smokeEnd && next >= smokeEnd) {
        _postRecipeAlert('Smoke is finished and heat is starting.');
      }
    }
    var t = prev;
    while (t < next) {
      var n = t + 30;
      if (n > next) n = next;
      _pushPlay(n);
      t = n;
    }
    _playCookT = next;
    _applyPlayLive(next);
    if (next < total) return;
    _completePlay();
  }

  void setCookMode(String mode) {
    if (!running) return;
    _cookMode = mode == 'Smoke' ? 'Smoke' : 'Heat';
    _cooldownT = 0;
    _fanOverride = null;
    _augerOverride = null;
    _hotrodOverride = null;
    state = state.copyWith(
      go: true,
      cookMode: _cookMode,
      setpointF: _displaySetpoint,
      statusMsg: _cookMode == 'Smoke' ? 'Smoking' : 'Heating',
      fanOn: _fanOverride ?? true,
    );
    notifyListeners();
  }

  void setPLevel(String level) {
    if (!running) return;
    if (!Cs1PotEntities.pLevels.contains(level)) return;
    _pLevel = level;
    state = state.copyWith(pLevel: level);
    notifyListeners();
  }

  void toggleManualFan() {
    if (!running) return;
    final cur = _fanOverride ?? state.fanOn;
    _fanOverride = !cur;
    state = state.copyWith(fanOn: _fanOverride);
    notifyListeners();
  }

  void toggleManualAuger() {
    if (!running) return;
    final cur = _augerOverride ?? state.augerOn;
    _augerOverride = !cur;
    _applyAuger(_augerOverride!, at: DateTime.now());
    state = state.copyWith(
      manualAugerHold: _augerOverride,
      augerOn: _augerOverride,
    );
    notifyListeners();
  }

  void toggleManualHotrod() {
    if (!running) return;
    final cur = _hotrodOverride ?? state.hotrodOn;
    _hotrodOverride = !cur;
    state = state.copyWith(
      manualHotrodHold: _hotrodOverride,
      hotrodOn: _hotrodOverride,
    );
    notifyListeners();
  }

  void startPrime(int seconds) {
    if (!running) return;
    _primeTimer?.cancel();
    var left = seconds.clamp(1, 600);
    _augerOverride = true;
    state = state.copyWith(
      primeActive: true,
      augerOn: true,
      hotrodOn: false,
      statusMsg: 'Priming',
    );
    notifyListeners();
    _primeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      left -= 1;
      if (!running || left <= 0) {
        timer.cancel();
        _primeTimer = null;
        if (!running) return;
        _augerOverride = null;
        state = state.copyWith(
          primeActive: false,
          statusMsg: state.go
              ? (_cookMode == 'Smoke' ? 'Smoking' : 'Heating')
              : state.statusMsg,
        );
        notifyListeners();
        return;
      }
      state = state.copyWith(primeActive: true, augerOn: true, statusMsg: 'Priming');
      notifyListeners();
    });
  }

  /// HA Tuning tab reads this as synthetic cst/live while demo is on.
  Map<String, dynamic> get tuningLivePayload {
    final s = state;
    final augerOn = s.augerOn;
    final heatOn = _cookMode == 'Heat' && augerOn;
    return {
      'go': s.go,
      'cook_mode': s.cookMode,
      'p_level': s.pLevel,
      'setpoint_f': s.setpointF,
      'chamber_f': s.chamberF,
      'firepot_f': s.firepotF,
      'auger_on': augerOn,
      'fan_on': s.fanOn,
      'hotrod_on': s.hotrodOn,
      'status_msg': s.statusMsg,
      'status': s.statusMsg,
      'wifi_ssid': s.wifiSsid,
      'wifi_ip': s.wifiIp,
      'wifi_rssi': -58,
      'rssi': -58,
      'fw_s3': s.firmwareVersion,
      'fw_c5': s.commsFw,
      'auger_on_s': heatOn ? 2.4 : 0.0,
      'auger_off_s': heatOn ? 0.0 : 10.0,
      'heat_auger_on_s': 2.0,
      'heat_auger_off_s': 12.0,
      'pid_auger_on_s': 2.4,
      'pid_auger_off_s': 10.0,
      'pid_control_phase': 2,
      'pid_testing_mode': false,
      'testing_mode': false,
      'phase': _cookMode == 'Heat' ? 'heat' : 'smoke',
      'lighting': false,
      'relighting': false,
      'manual_auger': s.manualAugerHold,
      'manual_hotrod': s.manualHotrodHold,
      'manual_fan': _fanOverride ?? s.fanOn,
      'meater_battery_pct': _meaterBatteryPct,
      'pellet_pct': s.pelletPct,
      'pellet_distance_mm': s.pelletDistanceMm,
      'pellet_warn_pct': s.pelletWarnPct,
      'pellet_empty_mm': s.pelletCalEmptyMm,
      'pellet_full_mm': s.pelletCalFullMm,
      'pellet_tof_enabled': s.pelletTofEnabled,
      'p_off_s': [40, 50, 60, 70, 80, 180],
      'meat_probe_en': [1, 1, 1, 1],
      'meat_probe_cal_f': [
        for (var i = 0; i < 4; i++)
          i < s.meatProbeCalF.length ? s.meatProbeCalF[i] : 0,
      ],
      'meat_probe_profile': [
        for (var i = 0; i < 4; i++)
          i < s.meatProbeProfile.length ? s.meatProbeProfile[i] : 0,
      ],
      'meat_cal': [
        for (var i = 0; i < 2; i++)
          {
            'n': i < s.meatCalNames.length && s.meatCalNames[i].isNotEmpty
                ? s.meatCalNames[i]
                : 'Custom ${i + 1}',
            'u': i < s.meatCalUsed.length && s.meatCalUsed[i] ? 1 : 0,
          },
      ],
      'brightness_pct': s.brightnessPct,
      'relight_f': s.relightF,
      'chamber_cal_offset_f': s.chamberCalOffsetF,
      'firepot_tc': s.firepotTc,
      'cook_diag': false,
      'units_f': s.unitsFahrenheit,
      'childproof_enabled': s.childproofLockEnabled,
      'childproof_idle_min': s.childproofIdleMin,
      for (final e in _tuningNums.entries) e.key: e.value,
    };
  }

  void applyTuningField(String key, num value) {
    if (!running) return;
    if (_tuningNums.containsKey(key)) {
      _tuningNums[key] = value;
      notifyListeners();
    }
  }

  void applyDemoLinkFields(Map<String, dynamic> fields) {
    if (!running) return;
    for (final e in fields.entries) {
      final k = e.key;
      final v = e.value;
      if (k == 'setpoint_f' && v is num) {
        setSetpoint(v.toDouble());
        continue;
      }
      if (k == 'cook_mode' && v is String) {
        setCookMode(v);
        continue;
      }
      if (k == 'p_level' && v is String) {
        setPLevel(v);
        continue;
      }
      if (k == 'go' && v == false) {
        powerOff();
        continue;
      }
      if (k == 'fan_on' && v is bool) {
        _fanOverride = v;
        state = state.copyWith(fanOn: v);
        continue;
      }
      if (k == 'brightness_pct' && v is num) {
        state = state.copyWith(brightnessPct: v.clamp(10, 100).toDouble());
        continue;
      }
      if (k == 'relight_f' && v is num) {
        state = state.copyWith(relightF: v.toDouble());
        continue;
      }
      if (k == 'chamber_cal_offset_f' && v is num) {
        state = state.copyWith(chamberCalOffsetF: v.toDouble());
        continue;
      }
      if (k == 'pellet_warn_pct' && v is num) {
        state = state.copyWith(pelletWarnPct: v.toDouble());
        continue;
      }
      if (k == 'smoker_name' && v is String) {
        state = state.copyWith(smokerDisplayName: v.trim());
        continue;
      }
      if (k == 'units_f' && v is bool) {
        state = state.copyWith(unitsFahrenheit: v);
        continue;
      }
      if (k == 'childproof_enabled' && v is bool) {
        state = state.copyWith(childproofLockEnabled: v);
        continue;
      }
      if (k == 'childproof_idle_min' && v is num) {
        state = state.copyWith(childproofIdleMin: v.round());
        continue;
      }
      if (k == 'meat_probe_on' && fields['meat_probe'] is num) {
        final idx = (fields['meat_probe'] as num).round() - 1;
        if (idx >= 0 && idx < 4) {
          final on = List<bool>.from(state.meatProbeOn);
          if (idx < on.length) on[idx] = v == true;
          state = state.copyWith(meatProbeOn: on);
        }
        continue;
      }
      if (k == 'meat_probe_cal_f' && v is num && fields['meat_probe'] is num) {
        final idx = (fields['meat_probe'] as num).round() - 1;
        if (idx >= 0 && idx < 4) {
          final cal = List<double>.from(state.meatProbeCalF);
          while (cal.length < 4) {
            cal.add(0);
          }
          cal[idx] = v.toDouble().clamp(-50, 50);
          state = state.copyWith(meatProbeCalF: cal);
        }
        continue;
      }
      if (k == 'meat_probe_profile' && v is num && fields['meat_probe'] is num) {
        final idx = (fields['meat_probe'] as num).round() - 1;
        if (idx >= 0 && idx < 4) {
          final profiles = List<int>.from(state.meatProbeProfile);
          while (profiles.length < 4) {
            profiles.add(0);
          }
          profiles[idx] = v.round();
          state = state.copyWith(meatProbeProfile: profiles);
        }
        continue;
      }
      if (k == 'meat_cal_name' && v is String && fields['slot'] is num) {
        final slot = (fields['slot'] as num).round();
        if (slot >= 0 && slot < 2) {
          final names = List<String>.from(state.meatCalNames);
          while (names.length < 2) {
            names.add('Custom ${names.length + 1}');
          }
          final label = v.trim();
          if (label.isNotEmpty) {
            names[slot] = label;
            state = state.copyWith(meatCalNames: names);
          }
        }
        continue;
      }
      if (k == 'meat_cal' && v == 'save' && fields['slot'] is num) {
        final slot = (fields['slot'] as num).round();
        if (slot >= 0 && slot < 2) {
          final used = List<bool>.from(state.meatCalUsed);
          while (used.length < 2) {
            used.add(false);
          }
          used[slot] = true;
          var profiles = state.meatProbeProfile;
          if (fields['meat_probe'] is num) {
            final idx = (fields['meat_probe'] as num).round() - 1;
            if (idx >= 0 && idx < 4) {
              profiles = List<int>.from(profiles);
              while (profiles.length < 4) {
                profiles.add(0);
              }
              profiles[idx] = 5 + slot;
            }
          }
          state = state.copyWith(meatCalUsed: used, meatProbeProfile: profiles);
        }
        continue;
      }
      if (_tuningNums.containsKey(k) && v is num) {
        _tuningNums[k] = v;
      }
    }
    notifyListeners();
  }

  void cancelPrime() {
    if (!running) return;
    _primeTimer?.cancel();
    _primeTimer = null;
    if (_augerOverride == true && state.primeActive) _augerOverride = null;
    state = state.copyWith(
      primeActive: false,
      statusMsg: state.go
          ? (_cookMode == 'Smoke' ? 'Smoking' : 'Heating')
          : state.statusMsg,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _primeTimer?.cancel();
    recipeAlertSeq.dispose();
    super.dispose();
  }

  double get _displaySetpoint => _userSetpoint ?? _plannedSetpoint(_simSec);

  void _tick() {
    if (!running) return;
    _livePhase++;
    if (_playCookT != null) {
      _advancePlay();
      if (running) notifyListeners();
      return;
    }
    _glueHistoryToNow();

    if (!state.go) {
      _tickCooldown();
      return;
    }

    final snap = _snapshot(_simSec);
    var chamber = snap.chamber;
    if (_userSetpoint != null) {
      final cur = state.chamberF ?? chamber;
      chamber = cur + (_userSetpoint! - cur).clamp(-5.0, 5.0);
    }
    var hotrod = _hotrodOverride ?? snap.hotrod;
    var augerOn = _augerOverride ??
        (_cookMode == 'Smoke' ? _smokeAugerOn(_livePhase) : snap.augerOn);
    var fanOn = _fanOverride ?? true;
    var status = snap.status;
    if (_augerOverride == null) {
      _applyAuger(snap.augerOn, at: DateTime.now());
      augerOn = _auger;
    }
    if (state.primeActive) {
      augerOn = true;
      hotrod = false;
      status = 'Priming';
    }

    state = _chrome(
      state.copyWith(
        go: true,
        cookMode: _cookMode,
        pLevel: _pLevel,
        setpointF: _displaySetpoint,
        chamberF: chamber,
        firepotF: snap.firepot,
        pelletPct: snap.pellet,
        statusMsg: status,
        fanOn: fanOn,
        augerOn: augerOn,
        hotrodOn: hotrod,
        manualAugerHold: _augerOverride ?? false,
        manualHotrodHold: _hotrodOverride ?? false,
        primeActive: state.primeActive,
      ),
    );
    _syncProbes(_simSec);
    _syncPelletDistance();
    notifyListeners();
  }

  void _tickCooldown() {
    _cooldownT++;
    var chamber = state.chamberF ?? 78;
    var firepot = state.firepotF ?? 82;
    var pellet = state.pelletPct ?? 68;
    var status = state.statusMsg;
    if (_cooldownT <= 2) {
      status = 'Stopping...';
    } else if (chamber > 175) {
      status = 'Cooldown - Fan ON';
      chamber -= 0.35;
      firepot = (firepot - 1.2).clamp(60, 700);
    } else {
      status = 'Ready!';
    }
    pellet -= 0.004;
    chamber = chamber.clamp(60, 600);
    pellet = pellet.clamp(8, 100);
    final fanOn = _fanOverride ?? chamber > 175;
    final augerOn = state.primeActive || (_augerOverride ?? false);
    final hotrod = _hotrodOverride ?? false;
    if (state.primeActive) status = 'Priming';
    state = _chrome(
      state.copyWith(
        chamberF: chamber,
        firepotF: firepot,
        pelletPct: pellet,
        statusMsg: status,
        augerOn: augerOn,
        hotrodOn: hotrod,
        fanOn: fanOn,
        primeActive: state.primeActive,
      ),
    );
    _syncPelletDistance();
    notifyListeners();
  }

  void _glueHistoryToNow() {
    final origin = _origin;
    if (origin == null) return;
    final shift = DateTime.now().difference(origin);
    if (shift.inMilliseconds < 500) return;
    chamberHist.shift(shift);
    errorHist.shift(shift);
    firepotHist.shift(shift);
    setpointHist.shift(shift);
    for (final h in probeHist.values) {
      h.shift(shift);
    }
    for (final seg in augerSegs) {
      seg.start = seg.start.add(shift);
      final end = seg.end;
      if (end != null) seg.end = end.add(shift);
    }
    _origin = DateTime.now();
  }

  DateTime _wallAt(int simSec) {
    final origin = _origin ?? DateTime.now();
    final back = _cookDurationSec - simSec.clamp(0, _cookDurationSec);
    return origin.subtract(Duration(seconds: back));
  }

  double _plannedSetpoint(int t) => t >= _stallEnd ? 275 : 225;

  double _meatCurve(int t) {
    const start = 42.0;
    const stall = 165.0;
    const done = 206.0;
    if (t <= 0) return start;
    if (t <= _hit165) {
      final u = t / _hit165;
      return start + (stall - start) * _ease(u);
    }
    if (t < _stallEnd) {
      final u = (t - _hit165) / (_stallEnd - _hit165);
      return stall + math.sin(u * math.pi * 2) * 0.4;
    }
    if (t >= _cookDurationSec) return done;
    final denom = math.max(1, _cookDurationSec - _stallEnd);
    final u = ((t - _stallEnd) / denom).clamp(0.0, 1.0);
    return stall + (done - stall) * _ease(u);
  }

  /// Thicker spots stay behind the point until the climb, then catch up.
  int _lagSec(int t, int lag) {
    if (lag <= 0) return 0;
    if (t <= _stallEnd) return lag;
    final span = _cookDurationSec - _stallEnd;
    if (span <= 0) return 0;
    final u = ((t - _stallEnd) / span).clamp(0.0, 1.0);
    return (lag * (1 - _ease(u))).round();
  }

  double _blendDelta(int t, double mid, double end) {
    const fadeIn = 2 * 3600;
    var midAt = mid;
    if (t < fadeIn) {
      midAt = mid * _ease(t / fadeIn);
    }
    const tail = 45 * 60;
    final start = _cookDurationSec - tail;
    if (t <= start) return midAt;
    final u = ((t - start) / tail).clamp(0.0, 1.0);
    return midAt + (end - midAt) * _ease(u);
  }

  double _placed(int t, _DemoProbeDef d) {
    final lagged = (t - _lagSec(t, d.lagSec)).clamp(0, _cookDurationSec);
    return _meatCurve(lagged) + _blendDelta(t, d.deltaF, d.endDeltaF);
  }

  double _probeTemp(int t, int index) {
    final d = _demoProbes[index.clamp(0, _demoProbes.length - 1)];
    return _placed(t, d);
  }

  double _remoteTemp(int t, int index) {
    final d = _demoRemoteProbes[index.clamp(0, _demoRemoteProbes.length - 1)];
    return _placed(t, d);
  }

  double _meaterInternal(int t) => _meatCurve(t) + _demoMeater.deltaF;

  double _meaterAmbient(int t) {
    final pit = _snapshot(t).chamber;
    final meat = _meaterInternal(t);
    final air = pit - 8;
    return air < meat + 6 ? meat + 6 : air;
  }

  List<LiveProbeReading> _readings(
    List<_DemoProbeDef> defs,
    double Function(int) tempAt,
  ) {
    return [
      for (var i = 0; i < defs.length; i++)
        LiveProbeReading(
          id: defs[i].id,
          label: defs[i].label,
          tempF: tempAt(i),
          colorHex: defs[i].colorHex,
        ),
    ];
  }

  void _syncProbes(int t) {
    final internal = _meaterInternal(t);
    final ambient = _meaterAmbient(t);
    _meaterBatteryPct = (72 + (math.sin(t / 900) * 8)).round().clamp(55, 100);
    state = state.copyWith(
      meatProbeOn: const [true, true, true, true],
      probesLocal: ProbesLocalMqtt(
        probes: _readings(_demoProbes, (i) => _probeTemp(t, i)),
      ),
      probesCloud: ProbesCloudMqtt(
        thermoworksLinked: true,
        thermoworksProbes: _readings(_demoRemoteProbes, (i) => _remoteTemp(t, i)),
        meaterLinked: true,
        meaterProbes: [
          LiveProbeReading(
            id: _demoMeater.id,
            label: _demoMeater.label,
            tempF: _meaterInternal(t),
            colorHex: _demoMeater.colorHex,
            provider: 'meater',
            sensors: [
              LiveProbeSensorReading(
                number: '1',
                label: 'Internal',
                tempF: _meaterInternal(t),
              ),
              LiveProbeSensorReading(
                number: '2',
                label: 'Ambient',
                tempF: _meaterAmbient(t),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _recordHistoryAt(int s, _Snap snap) {
    final at = _wallAt(s);
    final sp = _plannedSetpoint(s);
    chamberHist.push(snap.chamber, force: true, at: at);
    firepotHist.push(snap.firepot, force: true, at: at);
    setpointHist.push(sp, force: true, at: at);
    errorHist.push(snap.chamber - sp, force: true, at: at);
    for (var i = 0; i < _demoProbes.length; i++) {
      final key = 'local:${_demoProbes[i].id}';
      probeHistFor(key).push(_probeTemp(s, i), force: true, at: at);
    }
    for (var i = 0; i < _demoRemoteProbes.length; i++) {
      final key = 'cloud:${_demoRemoteProbes[i].id}';
      probeHistFor(key).push(_remoteTemp(s, i), force: true, at: at);
    }
    probeHistFor('cloud:${_demoMeater.id}').push(_meaterInternal(s), force: true, at: at);
  }

  double _chamberTarget(int t) {
    if (_cookMode == 'Smoke') {
      return t >= _stallEnd ? 200 : 180;
    }
    if (t < 3600) {
      final denom = math.max(1, 3600 - _keepFireEnd);
      final u = ((t - _keepFireEnd) / denom).clamp(0.0, 1.0);
      return 196 + (225 - 196) * _ease(u);
    }
    if (t < _stallEnd) return 225;
    if (t < _pitBumpEnd) {
      final u = (t - _stallEnd) / (_pitBumpEnd - _stallEnd);
      return 225 + (275 - 225) * _ease(u.clamp(0.0, 1.0));
    }
    return 275;
  }

  _Snap _snapshot(int t) {
    t = t.clamp(0, _cookDurationSec);
    const ambient = 72.0;
    var chamber = ambient;
    var firepot = 78.0;
    var pellet = 92.0 - (t / _cookDurationSec) * 38;
    var status = 'Lighting';
    var hotrod = false;
    var augerOn = false;

    if (t < _dump1End) {
      final u = t / _dump1End;
      chamber = ambient + 28 * u;
      firepot = 78 + 140 * u;
      augerOn = true;
      hotrod = true;
    } else if (t < _gapEnd) {
      final u = (t - _dump1End) / (_gapEnd - _dump1End);
      chamber = 100 + 18 * u;
      firepot = 218 + 95 * u;
      hotrod = true;
    } else if (t < _dump2End) {
      final u = (t - _gapEnd) / (_dump2End - _gapEnd);
      chamber = 118 + 14 * u;
      firepot = 313 + 55 * u;
      augerOn = true;
      hotrod = true;
    } else if (t < _waitLitEnd) {
      final u = (t - _dump2End) / (_waitLitEnd - _dump2End);
      chamber = 132 + 52 * u;
      firepot = math.min(420, 368 + 40 * u);
      augerOn = u < 0.55;
      hotrod = firepot < 350;
    } else if (t < _keepFireEnd) {
      status = 'Heating';
      final u = (t - _waitLitEnd) / (_keepFireEnd - _waitLitEnd);
      chamber = 184 + 12 * u;
      firepot = 340 + 8 * math.sin(t / 4.0);
      augerOn = ((t - _waitLitEnd) ~/ 10) % 2 == 0;
    } else {
      status = _cookMode == 'Smoke' ? 'Smoking' : 'Heating';
      final target = _chamberTarget(t);
      final wobble =
          math.sin(t / 480.0) * 2.2 + math.sin(t / 90.0) * 0.8;
      chamber = (target + wobble).clamp(target - 4, target + 4);
      firepot = (330 + 25 * math.sin(t / 17.0)).clamp(300, 380);
      augerOn = _pidAugerOn(t, chamber, target);
    }

    chamber = chamber.clamp(ambient, 600);
    firepot = firepot.clamp(70, 700);
    pellet = pellet.clamp(12, 100);

    return _Snap(
      chamber: chamber,
      firepot: firepot,
      pellet: pellet,
      status: status,
      hotrod: hotrod,
      augerOn: augerOn,
    );
  }

  double _ease(double u) => u * u * (3 - 2 * u);

  bool _smokeAugerOn(int phase) {
    const onS = 15;
    final period = onS + _smokeOffSeconds(_pLevel);
    return (phase % period) < onS;
  }

  bool _pidAugerOn(int t, double chamber, double target) {
    if (_cookMode == 'Smoke') return _smokeAugerOn(t);
    final err = target - chamber;
    if (err > 25) return (t % 12) < 8;
    if (err > 5) return (t % 14) < 4;
    return (t % 20) < 2;
  }

  DeviceState _chrome(DeviceState base) {
    return base.copyWith(
      connected: true,
      smokerDisplayName: controllerName,
      linkLabel: 'Demo',
      settingsApiAvailable: true,
      pelletTofEnabled: true,
      pelletSensorInstalled: true,
      pelletWarnPct: base.pelletWarnPct > 0 ? base.pelletWarnPct : 20,
      pelletCalEmptyMm: base.pelletCalEmptyMm > 0 ? base.pelletCalEmptyMm : 200,
      pelletCalFullMm: base.pelletCalFullMm > 0 ? base.pelletCalFullMm : 50,
      wifiIp: _demoIp,
      wifiSsid: _demoSsid,
      lanHostname: _demoHost,
      firmwareVersion: '0.0.99',
      mqttBrokerHost: _demoIp,
      grillWifiStaUp: true,
      grillDataLive: true,
      lanLinkUp: true,
      bleLinkUp: true,
      vpnLinkUp: false,
      phoneTunnelUp: false,
      activePath: 'lan',
      activeTarget: _demoHost,
      portalCloudVisible: true,
      portalCloudUp: true,
      grillBlePaired: true,
      themeDark: true,
      brightnessPct: 88,
      unitsFahrenheit: true,
      meatCalNames: const ['Custom 1', 'Custom 2'],
      meatCalUsed: const [true, true],
      meatProbeProfile: const [5, 6, 0, 0],
    );
  }

  void _syncPelletDistance() {
    final pct = state.pelletPct ?? 0;
    final empty = state.pelletCalEmptyMm;
    final full = state.pelletCalFullMm;
    final dist = empty - (pct.clamp(0, 100) / 100.0) * (empty - full);
    state = state.copyWith(pelletDistanceMm: dist);
  }

  void _applyAuger(bool on, {DateTime? at}) {
    if (on == _auger && augerSegs.isNotEmpty) return;
    final now = at ?? DateTime.now();
    if (augerSegs.isNotEmpty && augerSegs.last.end == null) {
      augerSegs.last.end = now;
    }
    augerSegs.add(AugerSeg(start: now, on: on));
    _auger = on;
  }

  int _smokeOffSeconds(String p) {
    switch (p) {
      case 'P0':
        return 120;
      case 'P1':
        return 90;
      case 'P2':
        return 70;
      case 'P3':
        return 50;
      case 'P4':
        return 35;
      case 'Adaptive':
        return 55;
      default:
        return 90;
    }
  }
}

class _Snap {
  const _Snap({
    required this.chamber,
    required this.firepot,
    required this.pellet,
    required this.status,
    required this.hotrod,
    required this.augerOn,
  });

  final double chamber;
  final double firepot;
  final double pellet;
  final String status;
  final bool hotrod;
  final bool augerOn;
}

class _PlayFrame {
  const _PlayFrame({
    required this.chamber,
    required this.firepot,
    required this.probe,
    required this.probe2,
    required this.setpoint,
    required this.status,
    required this.mode,
    required this.pLevel,
    required this.hotrod,
    required this.auger,
    required this.step,
    required this.waitTemp,
    required this.remainingS,
  });

  final double chamber;
  final double firepot;
  final double probe;
  final double probe2;
  final double setpoint;
  final String status;
  final String mode;
  final String pLevel;
  final bool hotrod;
  final bool auger;
  final int step;
  final bool waitTemp;
  final int remainingS;
}
