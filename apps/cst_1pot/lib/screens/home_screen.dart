import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../all_temps_vps_sync.dart';
import '../automation_semantics.dart';
import '../cook_theme.dart';
import '../link_trace.dart';
import '../phone_app_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../phone_link_policy.dart';
import '../models/device_state.dart';
import '../models/esphome_entities.dart';
import '../temp_history.dart';
import '../widgets/cook_chamber_graph.dart';
import '../widgets/connection_method_badge.dart';
import '../widgets/portal_cloud_icon.dart';
import '../widgets/cook_actuator_badges.dart';
import '../widgets/cook_gauge.dart';
import '../widgets/graph_pinch_zoom.dart';
import '../widgets/ha_embed_control_title.dart';
import '../widgets/home_controller_picker.dart';
import '../widgets/set_temp_wheel.dart';
import '../pellet_level_hw.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.link,
    required this.demo,
    this.vpsSync,
    this.onOpenConnect,
    this.onReconfigure,
    this.onSwitchController,
    this.onAddController,
    this.onPairController,
    this.onManageControllers,
    this.onOpenRunningRecipe,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final AllTempsVpsSync? vpsSync;
  final Future<void> Function()? onOpenConnect;
  final VoidCallback? onReconfigure;
  final Future<void> Function(String deviceId)? onSwitchController;
  final VoidCallback? onAddController;
  final Future<void> Function(String deviceId)? onPairController;
  final VoidCallback? onManageControllers;

  /// Opens the recipe the controller is running.
  final VoidCallback? onOpenRunningRecipe;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Set +/- row height (circle diameter plus the wheel's vertical padding).
  /// Smoke pills use the same slot so the graph does not move.
  static const _setControlRowH = 56 * 1.15 * 1.15 + 8;

  /// Pellet level bar only (not smoke pills).
  static const _pelletBarUpPx = 6.0;

  /// Extra chamber graph height when the mid section moves up.
  static const _graphExpandPx = 10.0;

  /// Grow the chamber graph toward the grill status bar.
  static const _graphExpandDownPx = 8.0;

  /// Nudge chamber graph + legend down from the pellet row.
  static const _graphDownPx = 4.0;

  /// Gauge, SET, smoke, and pellet row shift down (less negative pull-up).
  static const _cookBlockDownPx = 3.0;

  /// Nudge cook + graph below OFF / Heat / Smoke (room at screen bottom).
  static const _belowModeDownPx = 12.0;

  /// Extra graph top inset after the controller name line (shorter plot area).
  static const _graphCompressForNameLinePx = 10.0;

  final TempHistory _history = TempHistory();
  final TempHistory _error = TempHistory();
  final TempHistory _firepot = TempHistory();
  final List<AugerSeg> _auger = [];
  bool? _lastAuger;
  int _windowIdx = 4;
  String? _cmdError;

  // Optimistic UI for SET and smoke level: shown instantly, sent to the
  // smoker (SET debounced), cleared on the smoker's ack, reverted with a
  // brief message if it doesn't confirm. Live updates don't override these
  // while a change is pending.
  static const _setDebounce = Duration(milliseconds: 400);

  /// After the command is sent, keep the tapped number if the controller
  /// still reports the previous one.
  static const _setReadbackHold = Duration(seconds: 2);
  double? _optSet;
  Timer? _setTimer;
  int _setSeq = 0;
  int? _optPill;
  int _pillSeq = 0;
  String? _optMode;
  int _modeSeq = 0;
  DateTime? _demoDoorUntil;

  /// Top inset for [CookChamberGraph] below the pellet row (measured each frame).
  final _cookBlockMeasureKey = GlobalKey();
  double _graphTopInset = 254;

  @override
  void initState() {
    super.initState();
    widget.link.state.addListener(_onLiveState);
    widget.link.controllerSwitchTick.addListener(_onControllerSwitch);
    widget.link.pathPrompt.addListener(_onPathPrompt);
    widget.demo.addListener(_onDemo);
    widget.vpsSync?.addListener(_onVpsChamberBackfill);
    widget.vpsSync?.attachChamberHistory(_history);
    _onLiveState();
  }

  @override
  void dispose() {
    _setTimer?.cancel();
    _demoDoorUntil = null;
    widget.vpsSync?.removeListener(_onVpsChamberBackfill);
    widget.vpsSync?.detachChamberHistory(_history);
    widget.link.state.removeListener(_onLiveState);
    widget.link.controllerSwitchTick.removeListener(_onControllerSwitch);
    widget.link.pathPrompt.removeListener(_onPathPrompt);
    widget.demo.removeListener(_onDemo);
    super.dispose();
  }

  bool get _useVpsChamberFallback =>
      !widget.demo.running && !widget.link.state.value.grillDataLive;

  double? _chamberForGauge(DeviceState s) {
    if (s.chamberF != null) return s.chamberF;
    if (_useVpsChamberFallback && widget.vpsSync?.chamberF != null) {
      return widget.vpsSync!.chamberF;
    }
    return null;
  }

  void _onVpsChamberBackfill() {
    if (widget.demo.running || !mounted) return;
    final s = widget.link.state.value;
    if (!_useVpsChamberFallback || s.chamberF != null) {
      if (mounted) setState(() {});
      return;
    }
    final pit = widget.vpsSync?.chamberF;
    if (pit != null) {
      _history.push(pit, force: true);
    }
    if (mounted) setState(() {});
  }

  Future<void> _onPathPrompt() async {
    final prompt = widget.link.pathPrompt.value;
    if (prompt == null || !mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(prompt.kind == 'keep_trying' ? 'VPN failed' : 'Start VPN?'),
        content: Text(prompt.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(prompt.kind == 'keep_trying' ? 'No' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(prompt.kind == 'keep_trying' ? 'Keep trying' : 'Start'),
          ),
        ],
      ),
    );
    prompt.answer(yes == true);
  }

  void _onDemo() {
    if (mounted) setState(() {});
  }

  void _onControllerSwitch() {
    _history.clear();
    _optSet = null;
    _optPill = null;
    _optMode = null;
    if (mounted) setState(() {});
  }

  /// Width of the gauge row inside the slot under the mode bar.
  ///
  /// [slotW] and [slotH] are that slot (LayoutBuilder). The horseshoe is
  /// sized from the row width, so a wide short slot would paint the arc and
  /// the center temperature through the banner. When the width-sized block
  /// fits, the row stays full width (iPhone). Otherwise the row is the
  /// smaller of the two sides, narrowed until the dial, the setpoint, and
  /// anything under the arc fit in [slotH].
  double _cookGaugeRowWidth({
    required double slotW,
    required double slotH,
    required double Function(double rowWidth) blockHeight,
  }) {
    if (slotW <= 0 || !slotW.isFinite) return 0;
    if (slotH <= 0 || !slotH.isFinite) return slotW;
    if (blockHeight(slotW) <= slotH) return slotW;
    final cap = math.min(slotW, slotH);
    var lo = math.min(80.0, cap);
    var hi = cap;
    if (blockHeight(lo) > slotH) return lo;
    for (var i = 0; i < 20; i++) {
      final mid = (lo + hi) / 2;
      if (blockHeight(mid) <= slotH) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Layout height of the gauge, the setpoint (or smoke pills), and the
  /// rows under them. Matches the cook column in [build].
  double _cookBlockHeight({
    required double rowWidth,
    required double railW,
    required double leftHalf,
    required double rightHalf,
    required TextScaler scaler,
    required bool smokePills,
    required bool runningTime,
    required bool pellets,
  }) {
    final type = CookGauge.typographyFor(rowWidth, railW, leftHalf, rightHalf);
    // Same floor as the gauge box in [build]: the rail stack.
    const railStack =
        kCookHomeRailRowHeight * 3 + kCookHomeRailRowGap * 2 + 2;
    final gaugeH = math.max(
      CookGauge.preferredHeight(
        rowWidth,
        railW,
        leftHalf,
        rightHalf,
        type,
        scaler: scaler,
      ),
      railStack,
    );
    // Wheel: circle diameter grows with the arc, plus the 4 px padding
    // above and below. Smoke pills use the fixed slot instead.
    final controlH = smokePills
        ? _setControlRowH
        : (_setControlRowH - 8) * type.scale + 8;
    var h = gaugeH + 4 + controlH;
    if (runningTime) {
      h += _cookTextHeight(
        'Running Time 00:00:00',
        CookChamberGraphTitleStyle.text(color: CookTheme.muted),
        scaler,
        rowWidth,
      );
    }
    h += 2;
    if (pellets) {
      h += 5;
      final label = _cookTextHeight(
        'Pellet Sensor',
        const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          height: 1.0,
        ),
        scaler,
        rowWidth,
      );
      h += math.max(10.0, label);
    }
    return h;
  }

  double _cookTextHeight(
    String text,
    TextStyle style,
    TextScaler scaler,
    double maxWidth,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 2,
    )..layout(maxWidth: math.max(1, maxWidth));
    return painter.height;
  }

  /// Full-width row is returned as [child]. A shorter row is centered so
  /// Fan / Auger stay on the dial instead of the screen edge.
  Widget _fitCookRow({
    required double width,
    required double maxWidth,
    required Widget child,
  }) {
    if (width >= maxWidth - 0.5) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(width: width, child: child),
    );
  }

  void _scheduleCookBlockMeasure(double cookBlockPullUp) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box =
          _cookBlockMeasureKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final top =
          box.size.height -
          cookBlockPullUp +
          _cookBlockDownPx +
          5 -
          _graphExpandPx +
          _graphCompressForNameLinePx;
      if (top > 40 && (top - _graphTopInset).abs() > 0.5) {
        setState(() => _graphTopInset = top);
      }
    });
  }

  void _onLiveState() {
    if (widget.demo.running) {
      if (mounted) setState(() {});
      return;
    }
    final s = widget.link.state.value;
    _reconcileOptCook(s);
    _reconcileOptPill(s);
    final hadSamples = _history.samples.isNotEmpty;
    _history.push(s.chamberF, force: !hadSamples && s.chamberF != null);
    _firepot.push(s.firepotF);
    if (s.chamberF != null) {
      _error.push(s.chamberF! - s.setpointF);
    }
    final on = s.augerOn || s.primeActive;
    if (_lastAuger != on) {
      final now = DateTime.now();
      if (_auger.isNotEmpty && _auger.last.end == null) {
        _auger.last.end = now;
      }
      _auger.add(AugerSeg(start: now, on: on));
      _lastAuger = on;
    }
    if (mounted) setState(() {});
  }

  Future<void> _runCmd(Future<void> action) async {
    if (widget.demo.running) return;
    setState(() => _cmdError = null);
    try {
      await action;
    } catch (e) {
      setState(() => _cmdError = e.toString());
    }
  }

  bool _recipeRunning(DeviceState s) {
    return s.recipeStatus.trim().toLowerCase() == 'running';
  }

  bool _recipeNeedsCancel(DeviceState s) {
    final status = s.recipeStatus.trim().toLowerCase();
    if (status == 'running' || status == 'waiting') return true;
    if (s.recipeWaiting) return true;
    if (s.recipeId.trim().isNotEmpty &&
        status != 'done' &&
        status != 'cancelled' &&
        status != 'idle' &&
        status != 'completed') {
      return true;
    }
    return false;
  }

  Future<bool> _confirmCancelRecipe() async {
    final yes = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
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
    return yes == true;
  }

  Future<void> _tapOff() async {
    if (widget.demo.running) {
      widget.demo.powerOff();
      setState(() {});
      return;
    }
    final recipeOn = _recipeNeedsCancel(widget.link.state.value);
    if (recipeOn) {
      final yes = await _confirmCancelRecipe();
      if (!yes || !mounted) return;
      await _runCmd(widget.link.cancelWaitingRecipe());
      if (!mounted || _cmdError != null) return;
    }
    setState(() {
      _optMode = 'Off';
      _optPill = null;
      _cmdError = null;
    });
    await _runCmd(widget.link.powerOff());
  }

  void _reconcileOptCook(DeviceState s) {
    final mode = _optMode;
    if (mode == null) return;
    if (mode == 'Off') {
      if (!s.go) {
        _optMode = null;
      } else if (s.go &&
          (s.cookMode == 'Heat' || s.cookMode == 'Smoke')) {
        // Panel started Heat/Smoke while the phone was showing Off.
        _optMode = null;
      }
      return;
    }
    if (mode == 'Heat') {
      if (s.go && s.cookMode == 'Heat') {
        _optMode = null;
      } else if (s.cookMode != 'Heat' || !s.go) {
        _optMode = null;
      }
      return;
    }
    if (mode == 'Smoke') {
      if (s.go && s.cookMode == 'Smoke') {
        _optMode = null;
      } else if (s.cookMode != 'Smoke' || !s.go) {
        _optMode = null;
      }
    }
  }

  void _reconcileOptPill(DeviceState s) {
    final opt = _optPill;
    if (opt == null) return;
    final fromGrill = Cs1PotEntities.smokePillForPLevel(s.pLevel);
    if (fromGrill == opt) _optPill = null;
  }

  Future<void> _tapMode(String mode) async {
    if (widget.demo.running) {
      widget.demo.setCookMode(mode);
      setState(() {});
      return;
    }
    LinkTrace.instance.path('tap mode $mode');
    final seq = ++_modeSeq;
    setState(() {
      _optMode = mode;
      _cmdError = null;
    });
    try {
      await widget.link.engageCookMode(mode);
      if (mounted && seq == _modeSeq) {
        setState(() {
          _reconcileOptCook(widget.link.state.value);
        });
      }
    } catch (e) {
      if (mounted && seq == _modeSeq) {
        setState(() => _optMode = null);
        _notConfirmed(e);
      }
    }
  }

  Future<void> _tapSmokePill(int pill) async {
    if (widget.demo.running) {
      widget.demo.setPLevel(Cs1PotEntities.pLevelForSmokePill(pill));
      setState(() {});
      return;
    }
    final seq = ++_pillSeq;
    setState(() => _optPill = pill);
    try {
      await widget.link.setPLevel(Cs1PotEntities.pLevelForSmokePill(pill));
      if (mounted && seq == _pillSeq) {
        setState(() => _reconcileOptPill(widget.link.state.value));
      }
    } catch (e) {
      if (mounted && seq == _pillSeq) {
        setState(() => _optPill = null);
        _notConfirmed(e);
      }
    }
  }

  Future<void> _toggleOutput(Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      if (mounted) _notConfirmed(e);
    }
  }

  void _notConfirmed([Object? error]) {
    final raw = error?.toString() ?? '';
    final text = raw.contains(PhoneLinkPolicy.cloudViewLockedMessage)
        ? PhoneLinkPolicy.cloudViewLockedMessage
        : raw.contains('Controller rejected')
        ? 'Controller rejected the command'
        : raw.contains("Controller didn't confirm")
            ? raw.replaceFirst('Exception: ', '').trim()
            : "Controller didn't confirm";
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// One 5 F step (tap or hold-repeat). Instant on screen; sent after the
  /// steps stop for [_setDebounce].
  void _nudgeSet(int dir) {
    if (widget.demo.running) {
      widget.demo.adjustSetpoint(dir * 5.0);
      return;
    }
    final base = _optSet ?? widget.link.state.value.setpointF;
    final next = ((base / 5).round() * 5.0 + dir * 5)
        .clamp(SetTempWheel.minF, SetTempWheel.maxF)
        .toDouble();
    setState(() => _optSet = next);
    _setTimer?.cancel();
    _setTimer = Timer(_setDebounce, () => _sendSet(next));
  }

  bool _heatingNow(DeviceState s, bool heatOn) {
    final status = s.statusMsg.toLowerCase();
    if (status.contains('light') || status.contains('load')) return false;
    return heatOn;
  }

  Future<void> _armDoor(bool demoOn) async {
    if (demoOn) {
      setState(
        () => _demoDoorUntil = DateTime.now().add(const Duration(seconds: 120)),
      );
      return;
    }
    try {
      await widget.link.setDoorMode(true);
    } catch (e) {
      if (mounted) _notConfirmed(e);
    }
  }

  Future<void> _cancelDoor(bool demoOn) async {
    if (demoOn) {
      setState(() => _demoDoorUntil = null);
      return;
    }
    try {
      await widget.link.setDoorMode(false);
    } catch (e) {
      if (mounted) _notConfirmed(e);
    }
  }

  Future<void> _sendSet(double v) async {
    _setTimer?.cancel();
    final seq = ++_setSeq;
    final sentAt = DateTime.now();
    setState(() => _optSet = v);
    try {
      await widget.link.setSetpoint(v);
      if (!mounted || seq != _setSeq) return;
      // The link paints the tapped number immediately, so a match in
      // state.value is not the controller. Keep the local number for the
      // rest of the hold even after the command is acknowledged.
      final left = _setReadbackHold - DateTime.now().difference(sentAt);
      if (left > Duration.zero) {
        await Future<void>.delayed(left);
      }
      if (mounted && seq == _setSeq) setState(() => _optSet = null);
    } catch (e) {
      if (mounted && seq == _setSeq) {
        setState(() => _optSet = null);
        _notConfirmed(e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final demoOn = widget.demo.running;
    final s = demoOn ? widget.demo.state : widget.link.state.value;
    final portalView = widget.link.viewOnly;
    final cookLive = portalView
        ? widget.link.state.value.connected
        : widget.link.cookPathLive;
    // Demo cook is always local. The web EsphomeLink is view-only (portal
    // Live), which used to disable Heat / Smoke / Off and the setpoint
    // buttons in the website demo too.
    final cookControlsEnabled =
        demoOn ||
        (!portalView &&
            !widget.link.controlLocked &&
            cookLive &&
            widget.link.commandTargetVerified);
    final offOn = demoOn
        ? !s.go
        : (_optMode == 'Off' || (_optMode == null && !s.go));
    final heatOn = demoOn
        ? (s.go && s.cookMode == 'Heat')
        : (_optMode == 'Heat' ||
            (_optMode == null && s.go && s.cookMode == 'Heat'));
    final smokeOn = demoOn
        ? (s.go && s.cookMode == 'Smoke')
        : (_optMode == 'Smoke' ||
            (_optMode == null && s.go && s.cookMode == 'Smoke'));
    // P-level row only while Smoke is live (not OFF / Heat).
    final showSmokeLevel = !offOn && smokeOn;
    final pill = demoOn
        ? Cs1PotEntities.smokePillForPLevel(s.pLevel)
        : (_optPill ??
            (widget.link.grillCookSynced
                ? Cs1PotEntities.smokePillForPLevel(s.pLevel)
                : null));
    final shownSet = demoOn ? s.setpointF : (_optSet ?? s.setpointF);
    final hist = demoOn ? widget.demo.chamberHist : _history;
    final demoSpan = widget.demo.graphWindow;

    // Pull gauge / SET / smoke / pellets up so the arc top sits on the mode row.
    final cookBlockPullUp = 12.0;
    _scheduleCookBlockMeasure(cookBlockPullUp);

    final demoDoor =
        _demoDoorUntil != null && DateTime.now().isBefore(_demoDoorUntil!);
    final doorOn = demoOn ? demoDoor : s.doorMode;
    final doorLeft = demoOn
        ? (_demoDoorUntil == null
              ? 0
              : _demoDoorUntil!.difference(DateTime.now()).inSeconds.clamp(0, 120))
        : (s.doorLeftS > 0 ? s.doorLeftS : (s.doorMode ? 120 : 0));
    final doorHold = _heatingNow(s, heatOn) && cookControlsEnabled && !doorOn;

    return Stack(
      children: [
        DecoratedBox(
      decoration: BoxDecoration(gradient: CookTheme.pageGradient),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 5),
          child: LayoutBuilder(
            builder: (context, columnConstraints) {
              final scaler = MediaQuery.textScalerOf(context);
              final rightRailLabels = <String>[
                'VPN',
                'Wi-Fi',
                'BLE',
                if (s.portalCloudUp) 'Cloud',
              ];
              final railW = cookHomeRailWidth(
                scaler: scaler,
                rightLabels: rightRailLabels,
              );
              final leftHalf = cookRailContentHalfWidth(const [
                'Fan',
                'Auger',
                'Ign',
              ], scaler: scaler);
              final rightHalf = cookRailContentHalfWidth(
                rightRailLabels,
                scaler: scaler,
              );
              return Column(
                children: [
                  if (widget.link.capabilities.controllerPicker) ...[
                    HomeControllerPicker(
                      link: widget.link,
                      demo: widget.demo,
                      onSelectController:
                          widget.onSwitchController ?? (_) async {},
                      onAddController: widget.onAddController ?? () {},
                      onPairController: widget.onPairController ?? (_) async {},
                      onManageControllers: widget.onManageControllers,
                    ),
                    const SizedBox(height: 4),
                  ] else if (widget.link.capabilities.embedded) ...[
                    HaEmbeddedControlTitle(
                      link: widget.link,
                      demo: widget.demo,
                    ),
                    const SizedBox(height: 4),
                  ],
                  _ModeHeader(
                    offOn: offOn,
                    heatOn: heatOn,
                    smokeOn: smokeOn,
                    enabled: cookControlsEnabled,
                    onOff: _tapOff,
                    onHeat: () => _tapMode('Heat'),
                    onSmoke: () => _tapMode('Smoke'),
                  ),
                  const SizedBox(height: _belowModeDownPx),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, slot) {
                        final rowW = _cookGaugeRowWidth(
                          slotW: slot.maxWidth,
                          slotH: slot.maxHeight,
                          blockHeight: (rowWidth) => _cookBlockHeight(
                            rowWidth: rowWidth,
                            railW: railW,
                            leftHalf: leftHalf,
                            rightHalf: rightHalf,
                            scaler: scaler,
                            smokePills: showSmokeLevel,
                            runningTime: heatOn || smokeOn,
                            pellets:
                                pelletLevelHardwareAvailableFor(s) &&
                                s.pelletTofEnabled,
                          ),
                        );
                        return Stack(
                      clipBehavior: Clip.none,
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: _graphTopInset + _graphDownPx,
                          bottom: -_graphExpandDownPx,
                          child: LayoutBuilder(
                            builder: (context, graphBox) {
                              // Title row plus padding is about 50 px. A
                              // shorter leftover cannot hold the card, and the
                              // column overflows across the setpoint.
                              if (graphBox.maxHeight < 64) {
                                return const SizedBox.shrink();
                              }
                              return CookChamberGraph(
                            key: const ValueKey('control-chamber-graph'),
                            history: hist,
                            fitFullHistoryOnDoubleTap: true,
                            titleRowOffsetY: -8,
                            setpointF: shownSet,
                            unitsFahrenheit: s.unitsFahrenheit,
                            titlePrefix: demoOn ? 'Cook' : 'Chamber',
                            window: demoOn
                                ? demoSpan
                                : GraphTimeWindows.values[_windowIdx],
                            windowLimit: demoOn ? demoSpan : null,
                            elapsedOrigin:
                                demoOn ? widget.demo.cookStartedAt : null,
                            extraSeries: demoOn
                                ? [
                                    (
                                      history: widget.demo.meatHist,
                                      color: const Color(0xFF22D3EE),
                                      label: 'Point',
                                    ),
                                    (
                                      history: widget.demo.probeHistFor(
                                        'local:meat2',
                                      ),
                                      color: const Color(0xFF3B82F6),
                                      label: 'Flat',
                                    ),
                                    (
                                      history: widget.demo.probeHistFor(
                                        'local:meat3',
                                      ),
                                      color: const Color(0xFFA78BFA),
                                      label: 'Tip',
                                    ),
                                  ]
                                : const [],
                            onZoomIn: () {
                              setState(() {
                                _windowIdx = GraphTimeWindows.zoomIn(
                                  _windowIdx,
                                );
                              });
                            },
                            onZoomOut: () {
                              setState(() {
                                _windowIdx = GraphTimeWindows.zoomOut(
                                  _windowIdx,
                                );
                              });
                            },
                          );
                            },
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: _fitCookRow(
                            width: rowW,
                            maxWidth: slot.maxWidth,
                            child: Transform.translate(
                            offset: Offset(
                              0,
                              -cookBlockPullUp + _cookBlockDownPx,
                            ),
                            child: Column(
                              key: _cookBlockMeasureKey,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                LayoutBuilder(
                                  builder: (context, c) {
                                    final gaugeType = CookGauge.typographyFor(
                                      c.maxWidth,
                                      railW,
                                      leftHalf,
                                      rightHalf,
                                    );
                                    // The arc can be shorter than the Fan / Auger / Ign
                                    // stack. The rail column is laid out inside the
                                    // gauge box, so the box stays at least that tall
                                    // or the three rows overflow. On a phone the arc
                                    // is already taller, so this does not move it.
                                    // +2: row boxes are 39 px, and subpixel text scale
                                    // still overflowed a 133 px column by ~1 px.
                                    const railStack =
                                        kCookHomeRailRowHeight * 3 +
                                        kCookHomeRailRowGap * 2 +
                                        2;
                                    final h = math.max(
                                      CookGauge.preferredHeight(
                                        c.maxWidth,
                                        railW,
                                        leftHalf,
                                        rightHalf,
                                        gaugeType,
                                        scaler: MediaQuery.textScalerOf(
                                          context,
                                        ),
                                      ),
                                      railStack,
                                    );
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                          height: h,
                                          child: CookGauge(
                                            chamberF: _chamberForGauge(s),
                                            firepotF: s.firepotF,
                                            showFirepot: s.firepotTc,
                                            firepotSensorError: s.firepotSensorError,
                                            setpointF: shownSet,
                                            unitsFahrenheit: s.unitsFahrenheit,
                                            setpointDragEnabled:
                                                cookControlsEnabled &&
                                                !showSmokeLevel,
                                            onSetpointDrag: (v) {
                                              _setTimer?.cancel();
                                              if (demoOn) {
                                                widget.demo.setSetpoint(v);
                                              } else {
                                                setState(() => _optSet = v);
                                              }
                                            },
                                            onSetpointDragEnd: (v) {
                                              if (demoOn) {
                                                widget.demo.setSetpoint(v);
                                              } else {
                                                _sendSet(v);
                                              }
                                            },
                                            railWidth: railW,
                                            leftContentHalfWidth: leftHalf,
                                            rightContentHalfWidth: rightHalf,
                                            typography: gaugeType,
                                            topBadge: _recipeRunning(s)
                                                ? _RecipeActivePill(
                                                    label: s.recipeAwaitUser
                                                        ? 'Continue'
                                                        : 'Recipe active',
                                                    onTap: s.recipeAwaitUser
                                                        ? () {
                                                            unawaited(widget.link.ackRecipe());
                                                            widget.onOpenRunningRecipe?.call();
                                                          }
                                                        : widget.onOpenRunningRecipe,
                                                  )
                                                : null,
                                            leftRail: CookActuatorBadges(
                                              fanOn: s.fanOn,
                                              augerOn:
                                                  s.augerOn || s.primeActive,
                                              hotrodOn: s.hotrodOn,
                                              enabled: demoOn
                                                  ? s.go
                                                  : cookControlsEnabled,
                                              onFanTap: () {
                                                if (demoOn) {
                                                  widget.demo.toggleManualFan();
                                                  setState(() {});
                                                } else {
                                                  unawaited(
                                                    _toggleOutput(
                                                      widget.link.toggleManualFan,
                                                    ),
                                                  );
                                                }
                                              },
                                              onAugerTap: () {
                                                if (demoOn) {
                                                  widget.demo
                                                      .toggleManualAuger();
                                                  setState(() {});
                                                } else {
                                                  unawaited(
                                                    _toggleOutput(
                                                      widget
                                                          .link
                                                          .toggleManualAuger,
                                                    ),
                                                  );
                                                }
                                              },
                                              onIgnTap: () {
                                                if (demoOn) {
                                                  widget.demo
                                                      .toggleManualHotrod();
                                                  setState(() {});
                                                } else {
                                                  unawaited(
                                                    _toggleOutput(
                                                      widget
                                                          .link
                                                          .toggleManualHotrod,
                                                    ),
                                                  );
                                                }
                                              },
                                            ),
                                            rightRail: CookHomeActiveLinkRail(
                                              state: s,
                                              demoLinks: demoOn,
                                              portalCloudRow:
                                                  s.portalCloudUp
                                                  ? PortalCloudBadge(
                                                      visible: true,
                                                      linked: true,
                                                    )
                                                  : null,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Transform.translate(
                                          offset: const Offset(0, -12),
                                          child: showSmokeLevel
                                              ? SizedBox(
                                                  height: _setControlRowH,
                                                  child: Center(
                                                    child: _SmokePills(
                                                      selected: pill,
                                                      enabled:
                                                          cookControlsEnabled,
                                                      onTap: _tapSmokePill,
                                                    ),
                                                  ),
                                                )
                                              : SetTempWheel(
                                                  setpointF: shownSet,
                                                  unitsFahrenheit:
                                                      s.unitsFahrenheit,
                                                  interiorScale:
                                                      gaugeType.scale,
                                                  setpointFontSize:
                                                      gaugeType.setpointFont,
                                                  enabled: cookControlsEnabled,
                                                  doorHoldEnabled: doorHold,
                                                  doorActive: doorOn,
                                                  onDoorHold: () =>
                                                      _armDoor(demoOn),
                                                  onMinus: () => _nudgeSet(-1),
                                                  onPlus: () => _nudgeSet(1),
                                                  onCommit: (v) {
                                                    if (demoOn) {
                                                      widget.demo.setSetpoint(
                                                        v,
                                                      );
                                                    } else {
                                                      _sendSet(v);
                                                    }
                                                  },
                                                ),
                                        ),
                                        if (heatOn || smokeOn)
                                          CookRunningTime(baseSeconds: s.cookRunS),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 2),
                                if (pelletLevelHardwareAvailableFor(s) &&
                                    s.pelletTofEnabled) ...[
                                  const SizedBox(height: 5),
                                  Transform.translate(
                                    offset: const Offset(0, -_pelletBarUpPx),
                                    child: _PelletLevelBar(
                                      pelletPct: s.pelletPct,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        ),
                      ],
                        );
                      },
                    ),
                  ),
                  if (_cmdError != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _cmdError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: CookTheme.error,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
        ),
        if (doorOn)
          _DoorDialog(
            leftS: doorLeft,
            onCancel: () => _cancelDoor(demoOn),
            onExpired: () {
              if (demoOn && mounted) setState(() => _demoDoorUntil = null);
            },
          ),
      ],
    );
  }
}

class _DoorDialog extends StatefulWidget {
  const _DoorDialog({
    required this.leftS,
    required this.onCancel,
    required this.onExpired,
  });

  final int leftS;
  final VoidCallback onCancel;
  final VoidCallback onExpired;

  @override
  State<_DoorDialog> createState() => _DoorDialogState();
}

class _DoorDialogState extends State<_DoorDialog> {
  late int _left;
  Timer? _tick;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    _left = widget.leftS.clamp(0, 120);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _left = (_left - 1).clamp(0, 120));
      if (_left == 0 && !_expired) {
        _expired = true;
        widget.onExpired();
      }
    });
  }

  @override
  void didUpdateWidget(covariant _DoorDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reported = widget.leftS.clamp(0, 120);
    if ((reported - _left).abs() > 2) {
      _left = reported;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xCC000000),
      child: Center(
        child: Material(
          color: CookTheme.card,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 240,
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF22D3EE), width: 2),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Door mode active',
                  style: TextStyle(
                    color: Color(0xFF22D3EE),
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '${_left}s',
                  style: TextStyle(
                    color: CookTheme.fg,
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: 120,
                  height: 40,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF22D3EE),
                      foregroundColor: const Color(0xFF000000),
                    ),
                    onPressed: widget.onCancel,
                    child: const Text('Cancel'),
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

class _RecipeActivePill extends StatelessWidget {
  const _RecipeActivePill({this.onTap, this.label = 'Recipe active'});

  final VoidCallback? onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: CookTheme.card,
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: CookTheme.fg, width: 1),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: CookTheme.fg,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeHeader extends StatelessWidget {
  const _ModeHeader({
    required this.offOn,
    required this.heatOn,
    required this.smokeOn,
    required this.enabled,
    required this.onOff,
    required this.onHeat,
    required this.onSmoke,
  });

  final bool offOn;
  final bool heatOn;
  final bool smokeOn;
  final bool enabled;
  final VoidCallback onOff;
  final VoidCallback onHeat;
  final VoidCallback onSmoke;

  @override
  Widget build(BuildContext context) {
    final anySelected = offOn || heatOn || smokeOn;
    final needsPick = enabled && !anySelected;
    final dark = PhoneAppTheme.instance.dark;
    final track = dark
        ? CookTheme.tertiaryFill
        : Color.lerp(CookTheme.card, CookTheme.fg, 0.10)!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (enabled && needsPick) ...[
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Select one',
              style: TextStyle(
                color: CookTheme.tint,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                height: 1.0,
              ),
            ),
          ),
          const SizedBox(height: 4),
        ],
        Opacity(
          opacity: enabled ? 1 : 0.45,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: track,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: needsPick
                    ? CookTheme.tint
                    : (dark ? Colors.transparent : CookTheme.separator),
                width: 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _ModeLabel(
                        text: 'OFF',
                        semanticsLabel: AutomationSemantics.modeOff,
                        active: offOn,
                        onTap: enabled ? onOff : null,
                        expand: true,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Expanded(
                      child: _ModeLabel(
                        text: 'Heat',
                        semanticsLabel: AutomationSemantics.modeHeat,
                        active: heatOn,
                        onTap: enabled ? onHeat : null,
                        expand: true,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Expanded(
                      child: _ModeLabel(
                        text: 'Smoke',
                        semanticsLabel: AutomationSemantics.modeSmoke,
                        active: smokeOn,
                        onTap: enabled ? onSmoke : null,
                        expand: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 3),
        ColoredBox(
          color: CookTheme.separator,
          child: const SizedBox(height: 0.5, width: double.infinity),
        ),
      ],
    );
  }
}

class _ModeLabel extends StatelessWidget {
  const _ModeLabel({
    required this.text,
    required this.semanticsLabel,
    required this.active,
    required this.onTap,
    this.expand = false,
  });

  final String text;
  final String semanticsLabel;
  final bool active;
  final VoidCallback? onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final tappable = onTap != null;
    return Semantics(
      label: semanticsLabel,
      button: true,
      enabled: tappable,
      child: ExcludeSemantics(
        child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: expand ? double.infinity : null,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: active ? CookTheme.tint : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Text(
            text,
            style: TextStyle(
              color: active
                  ? CookTheme.pillOnText
                  : (tappable
                        ? CookTheme.fg
                        : CookTheme.muted.withValues(alpha: 0.45)),
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              height: 1.0,
            ),
          ),
        ),
      ),
        ),
      ),
    );
  }
}

class _PelletLevelBar extends StatelessWidget {
  const _PelletLevelBar({required this.pelletPct});

  final double? pelletPct;

  static TextStyle get _labelStyle => TextStyle(
    color: CookTheme.muted,
    fontSize: 11,
    fontWeight: FontWeight.w600,
    height: 1.0,
  );

  @override
  Widget build(BuildContext context) {
    final pct = pelletPct;
    final fill = ((pct ?? 0).clamp(0.0, 100.0)) / 100.0;
    final pctText = pct == null ? '--' : '${pct.round()}%';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text('Pellet Sensor', style: _labelStyle),
        const SizedBox(width: 8),
        Expanded(
          child: SizedBox(
            height: 14,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: const Color(0xFF3F3F46), width: 0.5),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: fill <= 0 ? 0.001 : fill,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF22D3EE),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(pctText, style: _labelStyle),
      ],
    );
  }
}

class _SmokePills extends StatelessWidget {
  const _SmokePills({
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final int? selected;
  final bool enabled;
  final ValueChanged<int> onTap;

  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) {
    // Spread across the full width, evenly spaced, as large as fits.
    return LayoutBuilder(
      builder: (context, c) {
        // Square buttons, as large as five-across allows (capped at 72).
        final w = ((c.maxWidth - 4 * _gap) / 5).clamp(36.0, 72.0);
        final h = w;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var i = 1; i <= 5; i++)
              _SmokePill(
                n: i,
                width: w,
                height: h,
                selected: selected == i,
                onTap: enabled ? () => onTap(i) : null,
              ),
          ],
        );
      },
    );
  }
}

class _SmokePill extends StatelessWidget {
  const _SmokePill({
    required this.n,
    required this.width,
    required this.height,
    required this.selected,
    required this.onTap,
  });

  final int n;
  final double width;
  final double height;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Smoke level $n',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: width,
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? CookTheme.tint : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? CookTheme.tint : CookTheme.separator,
              width: selected ? 0 : 1,
            ),
            boxShadow: selected && !PhoneAppTheme.instance.dark
                ? CookTheme.cardShadow
                : (selected ? CookTheme.neonGlowSoft : null),
          ),
          // Painted so the digit's ink is exactly centred (Text centres the
          // line box, which leaves digits visually high).
          child: CustomPaint(
            size: Size(width, height),
            painter: _CenteredDigitPainter(
              text: '$n',
              color: selected ? CookTheme.pillOnText : CookTheme.tint,
              fontSize: height * 0.46,
            ),
          ),
        ),
      ),
    );
  }
}

class _CenteredDigitPainter extends CustomPainter {
  _CenteredDigitPainter({
    required this.text,
    required this.color,
    required this.fontSize,
  });

  final String text;
  final Color color;
  final double fontSize;

  @override
  void paint(Canvas canvas, Size size) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    // Digits have no descender: their ink spans baseline - capHeight ..
    // baseline. SF Pro cap height ~= 0.70 em.
    final baseline = tp.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final capH = fontSize * 0.70;
    final top = size.height / 2 + capH / 2 - baseline;
    tp.paint(canvas, Offset((size.width - tp.width) / 2, top));
  }

  @override
  bool shouldRepaint(covariant _CenteredDigitPainter old) =>
      old.text != text || old.color != color || old.fontSize != fontSize;
}
