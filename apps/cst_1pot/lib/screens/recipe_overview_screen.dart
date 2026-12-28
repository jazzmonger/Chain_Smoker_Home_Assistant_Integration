import 'dart:async';

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../models/device_state.dart';
import '../portal_api.dart';
import '../recipe_form.dart';
import '../temp_units.dart';
import '../temps_series_look.dart';
import '../widgets/cst_settings_list.dart';
import '../widgets/recipe_skip_pill.dart';
import '../widgets/recipe_text_pill.dart';

/// One account recipe: its steps, Load and Start, and live progress while the
/// controller runs it. Step timing runs on the controller; this page only
/// shows what the controller reports.
class RecipeOverviewScreen extends StatefulWidget {
  const RecipeOverviewScreen({
    super.key,
    required this.recipe,
    required this.link,
    this.demo,
    this.loadNow = false,
    this.onModify,
    this.onDelete,
  });

  final PortalRecipe recipe;
  final EsphomeLink link;
  final DemoCook? demo;

  /// Modify returns the saved recipe, true when the recipe was deleted from
  /// the editor, or null when nothing changed. Delete returns true when the
  /// recipe is gone. Null hides that pill.
  final Future<Object?> Function(PortalRecipe recipe)? onModify;
  final Future<bool> Function()? onDelete;

  /// Opened from a recipe row: send the load on entry.
  final bool loadNow;

  /// How many recipe pages are open. The shell does not stack another
  /// follow page on top of one that is already showing.
  static int openPages = 0;

  static final List<String> _openIds = [];

  /// The recipe on the topmost overview page, if any.
  static String? get topRecipeId => _openIds.isEmpty ? null : _openIds.last;

  @override
  State<RecipeOverviewScreen> createState() => _RecipeOverviewScreenState();
}

class _RecipeOverviewScreenState extends State<RecipeOverviewScreen> {
  /// Controller defaults: P1 cyan, P2 blue, P3 violet, P4 gray.
  static const _probeColors = <Color>[
    Color(0xFF22D3EE),
    Color(0xFF3B82F6),
    Color(0xFFA78BFA),
    Color(0xFFA1A1AA),
  ];
  bool _loading = false;
  bool _starting = false;
  /// Saved since this page opened. The controller still has the previous copy
  /// until Load is tapped again.
  bool _stale = false;
  PortalRecipe? _saved;

  /// Opened from a recipe row, which loads immediately. The choice row is up
  /// before the load request starts.
  late bool _awaitingFirst;
  bool _cancelling = false;
  bool _holding = false;
  bool _editing = false;
  String? _error;
  Timer? _loadTimeout;
  Timer? _clock;
  DateTime? _deadline;
  int _clockStep = -2;
  int _shownS = -1;
  bool _clockSuspended = false;
  bool _clockWaitTemp = false;
  final _listScroll = ScrollController();
  final _activeStepKey = GlobalKey();
  int _scrolledToStep = -2;

  @override
  void initState() {
    super.initState();
    _awaitingFirst = widget.loadNow;
    RecipeOverviewScreen.openPages++;
    RecipeOverviewScreen._openIds.add(widget.recipe.id);
    widget.link.state.addListener(_onState);
    widget.demo?.addListener(_onState);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      _tickClock();
      setState(() {});
    });
    if (widget.loadNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeReanchorClock();
      _maybeScrollActive();
    });
  }

  @override
  void dispose() {
    RecipeOverviewScreen.openPages--;
    final i = RecipeOverviewScreen._openIds.lastIndexOf(widget.recipe.id);
    if (i >= 0) RecipeOverviewScreen._openIds.removeAt(i);
    widget.link.state.removeListener(_onState);
    widget.demo?.removeListener(_onState);
    _loadTimeout?.cancel();
    _clock?.cancel();
    _listScroll.dispose();
    super.dispose();
  }

  PortalRecipe get _recipe => _saved ?? widget.recipe;

  bool get _demoOn => widget.demo?.running ?? false;

  DeviceState get _live =>
      _demoOn ? widget.demo!.state : widget.link.state.value;

  bool get _onController {
    final s = _live;
    return s.recipeId == _recipe.id &&
        (s.recipeStatus == 'waiting' ||
            s.recipeStatus == 'running' ||
            s.recipeStatus == 'done');
  }

  void _onState() {
    if (!mounted) return;
    if (_loading && _onController) {
      _loadTimeout?.cancel();
      _loading = false;
      _awaitingFirst = false;
    }
    final s = _live;
    if (_loading &&
        s.recipeLoadErr.isNotEmpty &&
        s.recipeLoadErrId == _recipe.id) {
      // The controller says why it could not load this recipe.
      _loadTimeout?.cancel();
      _loading = false;
      _awaitingFirst = false;
      _error = s.recipeLoadErr;
    }
    _maybeReanchorClock();
    setState(() {});
    _maybeScrollActive();
  }

  void _clearClock() {
    _deadline = null;
    _clockStep = -2;
    _shownS = -1;
    _clockSuspended = false;
    _clockWaitTemp = false;
  }

  /// Set the deadline only when the step or hold state changes. Between those
  /// events the countdown runs on this phone's clock.
  void _maybeReanchorClock() {
    final s = _live;
    final step = s.recipeStep;
    final running = _onController && s.recipeStatus == 'running';
    if (!running) {
      _clearClock();
      return;
    }

    if (s.recipeSuspended) {
      if (!_clockSuspended && _deadline != null) {
        final left = _deadline!.difference(DateTime.now()).inSeconds;
        _shownS = left < 0 ? 0 : left;
      } else if (!_clockSuspended && s.recipeRemainingS >= 0) {
        _shownS = s.recipeRemainingS;
      }
      _deadline = null;
      _clockStep = step;
      _clockSuspended = true;
      return;
    }

    if (_clockSuspended) {
      _clockSuspended = false;
      final remain = s.recipeRemainingS;
      if (remain >= 0) {
        _deadline = DateTime.now().add(Duration(seconds: remain));
        _clockStep = step;
        _tickClock();
      }
      return;
    }

    final remain = s.recipeRemainingS;
    if (remain < 0) {
      _deadline = null;
      _clockStep = step;
      _shownS = -1;
      _clockWaitTemp = s.recipeWaitTemp;
      return;
    }

    if (s.recipeWaitTemp) {
      _deadline = null;
      _clockStep = step;
      _clockWaitTemp = true;
      _shownS = remain;
      return;
    }

    final stepChanged = step != _clockStep;
    final waitCleared = _clockWaitTemp;
    _clockWaitTemp = false;

    if (_deadline == null || stepChanged || waitCleared) {
      _deadline = DateTime.now().add(Duration(seconds: remain));
      _clockStep = step;
      _tickClock();
    }
  }

  void _tickClock() {
    final d = _deadline;
    if (d == null) return;
    final left = d.difference(DateTime.now()).inSeconds;
    _shownS = left < 0 ? 0 : left;
  }

  Future<void> _load() async {
    if (_loading || !mounted) return;
    setState(() {
      _loading = true;
      _stale = false;
      _error = null;
    });
    try {
      if (_demoOn) {
        widget.demo!.loadRecipe(_recipe);
        _loadTimeout?.cancel();
        if (mounted) {
          setState(() {
            _loading = false;
            _awaitingFirst = false;
          });
        }
        return;
      }
      await widget.link.loadRecipe(_recipe.id);
      _loadTimeout?.cancel();
      _loadTimeout = Timer(const Duration(seconds: 45), () {
        if (!mounted || !_loading) return;
        setState(() {
          _loading = false;
          _awaitingFirst = false;
          _error = 'The controller did not answer. Try again.';
        });
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _awaitingFirst = false;
        _error = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      if (_demoOn) {
        widget.demo!.startRecipe(_recipe);
      } else {
        await widget.link.startWaitingRecipe();
      }
    } catch (e) {
      if (mounted) _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    setState(() {
      _cancelling = true;
      _error = null;
    });
    try {
      if (_demoOn) {
        widget.demo!.cancelRecipe();
      } else {
        await widget.link.cancelWaitingRecipe();
      }
    } catch (e) {
      if (mounted) _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _cancelling = false);
  }

  Future<void> _suspend() async {
    if (_holding) return;
    setState(() {
      _holding = true;
      _error = null;
    });
    try {
      if (_demoOn) {
        widget.demo!.suspendRecipe();
      } else {
        await widget.link.suspendRecipe();
      }
    } catch (e) {
      if (mounted) _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _holding = false);
  }

  Future<void> _ack() async {
    if (_holding) return;
    setState(() {
      _holding = true;
      _error = null;
    });
    try {
      if (_demoOn) {
        widget.demo!.resumeRecipe();
      } else {
        await widget.link.ackRecipe();
      }
    } catch (e) {
      if (mounted) _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _holding = false);
  }

  Future<void> _resume() async {
    if (_holding) return;
    setState(() {
      _holding = true;
      _error = null;
    });
    try {
      if (_demoOn) {
        widget.demo!.resumeRecipe();
      } else {
        await widget.link.resumeRecipe();
      }
    } catch (e) {
      if (mounted) _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _holding = false);
  }

  /// Bring the running step into view when the page opens or the step changes.
  void _maybeScrollActive() {
    final s = _live;
    final running = _onController && s.recipeStatus == 'running';
    if (!running) {
      _scrolledToStep = -2;
      return;
    }
    if (_scrolledToStep == s.recipeStep) return;
    _scrolledToStep = s.recipeStep;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _activeStepKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.25,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _askStep(int index) async {
    final active = _live.recipeStep;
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
    setState(() => _error = null);
    try {
      if (choice == 'skip') {
        if (_demoOn) {
          widget.demo!.skipRecipe();
        } else if (later) {
          await widget.link.markRecipeSkip(index);
        } else {
          await widget.link.skipRecipe();
        }
      } else if (choice == 'continue') {
        if (_demoOn) {
          widget.demo!.resumeRecipe();
        } else if (later) {
          await widget.link.clearRecipeSkip(index);
        } else {
          await widget.link.continueRecipe();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
      }
    }
  }

  List<int?> _probeIndexes(List<String> lines) {
    final stored = _recipe.steps;
    final active = recipeActiveSteps(stored);
    if (stored.isNotEmpty && active.length == lines.length) {
      return [for (final step in active) recipeStepProbeIndex(step)];
    }
    return [for (final line in lines) recipeTimelineProbeIndex(line)];
  }

  /// Live reading for a step that ends on a controller probe.
  _StepProbe? _probeOnStep(int index, List<String> lines, DeviceState s) {
    final indexes = _probeIndexes(lines);
    if (index < 0 || index >= indexes.length) return null;
    final jack = indexes[index];
    if (jack == null) return null;
    double? tempF;
    var name = '';
    for (final probe in s.probesLocal.probes) {
      if (probe.id != 'meat$jack') continue;
      tempF = probe.tempF;
      name = probe.label.trim();
      break;
    }
    if (name.isEmpty) {
      final names = widget.link.probeNamesLive;
      if (jack - 1 >= 0 && jack - 1 < names.length) {
        name = names[jack - 1].trim();
      }
    }
    final plain = name.isEmpty || name.toUpperCase() == 'P$jack';
    final colors = widget.link.tempsColorsLive;
    final slot = jack + 2;
    Color color = _probeColors[jack - 1];
    if (slot >= 0 && slot < colors.length) {
      color = tempsSeriesColorFromHex(colors[slot]) ?? color;
    }
    return _StepProbe(
      label: plain ? 'Probe $jack' : 'Probe $jack $name',
      value: tempF == null ? '--' : TempUnits.format(tempF, s.unitsFahrenheit),
      color: tempF == null ? CookTheme.muted : color,
    );
  }

  String _left(int s) {
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = (s % 60).toString().padLeft(2, '0');
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$sec';
    return '$m:$sec';
  }

  Future<void> _edit(Future<bool> Function() action) async {
    if (_editing) return;
    setState(() => _editing = true);
    var done = false;
    try {
      done = await action();
    } finally {
      if (mounted) setState(() => _editing = false);
    }
    if (done && mounted) Navigator.of(context).pop(true);
  }

  void _scrollTop() {
    if (!_listScroll.hasClients) return;
    _listScroll.animateTo(
      0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  /// Stay on this recipe after a save, at the top, so Load sends the new copy.
  Future<void> _modify() async {
    final modify = widget.onModify;
    if (modify == null || _editing) return;
    setState(() => _editing = true);
    Object? result;
    try {
      result = await modify(_recipe);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
    if (!mounted || result == null || result == false) return;
    if (result == true) {
      Navigator.of(context).pop(true);
      return;
    }
    if (result is PortalRecipe) {
      setState(() {
        _saved = result as PortalRecipe;
        _stale = true;
        _error = null;
      });
      _scrollTop();
    }
  }

  Widget _editPills(bool runningHere) {
    final modify = widget.onModify;
    final delete = widget.onDelete;
    if (modify == null && delete == null) return const SizedBox.shrink();
    final busy = _editing || runningHere;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (modify != null)
                RecipeTextPill(
                  key: const ValueKey('recipe-modify-pill'),
                  label: 'Modify',
                  large: true,
                  accent: const Color(0xFF3B82F6),
                  onPressed: busy ? null : () => unawaited(_modify()),
                ),
              if (modify != null && delete != null) const SizedBox(width: 14),
              if (delete != null)
                RecipeTextPill(
                  key: const ValueKey('recipe-delete-pill'),
                  label: 'Delete',
                  large: true,
                  cancel: true,
                  onPressed: busy ? null : () => unawaited(_edit(delete)),
                ),
            ],
          ),
          if (runningHere)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Cancel the running recipe to modify or delete it.',
                textAlign: TextAlign.center,
                style: TextStyle(color: CookTheme.muted, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _choiceRow({
    required String primary,
    required VoidCallback? onPrimary,
  }) {
    final modify = widget.onModify;
    final delete = widget.onDelete;
    final busy = _editing;
    Widget pill(String label, VoidCallback? onPressed, {bool cancel = false, Color? accent, Key? key}) {
      return Expanded(
        child: RecipeTextPill(
          key: key,
          label: label,
          fill: true,
          cancel: cancel,
          accent: accent,
          onPressed: onPressed,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          pill(
            primary,
            onPrimary,
            key: const ValueKey('recipe-start-pill'),
          ),
          if (modify != null) ...[
            const SizedBox(width: 8),
            pill(
              'Modify',
              busy ? null : () => unawaited(_modify()),
              accent: const Color(0xFF3B82F6),
              key: const ValueKey('recipe-modify-pill'),
            ),
          ],
          if (delete != null) ...[
            const SizedBox(width: 8),
            pill(
              'Delete',
              busy ? null : () => unawaited(_edit(delete)),
              cancel: true,
              key: const ValueKey('recipe-delete-pill'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final recipe = _recipe;
    final lines = recipe.lines;
    final s = _live;
    final here = _onController;
    final waiting = here && s.recipeStatus == 'waiting';
    final running = here && s.recipeStatus == 'running';
    final done = here && s.recipeStatus == 'done';
    final otherRunning = !here && s.recipeStatus == 'running';
    final activeStep = running ? s.recipeStep : -1;
    final doneBelow = done ? lines.length : (running ? s.recipeStep : 0);

    final String sub;
    if (_loading) {
      sub = 'Loading on the controller...';
    } else if (waiting && !_stale) {
      sub = '${lines.length} steps. Loaded. Tap Start to run.';
    } else if (_stale) {
      sub = '${lines.length} steps. Tap Load to send this recipe.';
    } else if (running && s.recipeAwaitUser) {
      sub = 'Waiting for you to continue. Step ${s.recipeStep + 1} of ${s.recipeStepCount}';
    } else if (running && s.recipeSuspended) {
      sub = 'Paused. Step ${s.recipeStep + 1} of ${s.recipeStepCount}';
    } else if (running) {
      sub = 'Running step ${s.recipeStep + 1} of ${s.recipeStepCount}';
    } else if (done) {
      sub = 'Done. All steps complete.';
    } else if (otherRunning) {
      sub = 'Another recipe is running on the controller.';
    } else {
      sub = lines.isEmpty ? 'No steps in this recipe.' : '${lines.length} steps';
    }

    final readyToStart = waiting && !_stale && !_loading;
    final showChoiceRow = !running &&
        !done &&
        !otherRunning &&
        lines.isNotEmpty &&
        (_loading || readyToStart || _stale || _awaitingFirst);
    Widget? action;
    final commandsOff = !_demoOn && widget.link.controlLocked;
    if (showChoiceRow || commandsOff) {
      action = null;
    } else if (running) {
      action = Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (s.recipeAwaitUser) ...[
            RecipeTextPill(
              label: 'Continue',
              large: true,
              accent: const Color(0xFF22D3EE),
              onPressed: _holding ? null : _ack,
            ),
            const SizedBox(height: 8),
          ],
          RecipeTextPill(
            label: s.recipeSuspended ? 'Resume' : 'Pause',
            large: true,
            accent: s.recipeSuspended
                ? const Color(0xFF22D3EE)
                : const Color(0xFF3B82F6),
            onPressed: _holding ? null : (s.recipeSuspended ? _resume : _suspend),
          ),
          const SizedBox(height: 8),
          RecipeTextPill(
            label: 'Cancel',
            large: true,
            cancel: true,
            onPressed: _cancelling ? null : _cancel,
          ),
        ],
      );
    } else if (!here && !otherRunning && lines.isNotEmpty) {
      action = RecipeTextPill(
        label: _loading ? 'Loading' : 'Load',
        onPressed: _loading || !s.connected ? null : _load,
      );
    }

    return GxSettingsScaffold(
      path: ['Recipes', recipe.name],
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: CookTheme.pageGradient),
        child: ListView(
          controller: _listScroll,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.name,
                        style: TextStyle(
                          color: CookTheme.fg,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        recipe.modifiedLabel.isEmpty
                            ? recipe.kindLabel
                            : '${recipe.kindLabel} · ${recipe.modifiedLabel}',
                        style: TextStyle(
                          color: recipe.system ? CookTheme.tint : CookTheme.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (action != null) ...[const SizedBox(width: 12), action],
              ],
            ),
            const SizedBox(height: 6),
            Text(sub, style: TextStyle(color: CookTheme.muted, fontSize: 14)),
            if (running && s.recipeChoice == 'skip')
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Skipped to the next step',
                  style: TextStyle(color: CookTheme.tint, fontSize: 14),
                ),
              ),
            if (running && s.recipeChoice == 'continue')
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Staying on this step',
                  style: TextStyle(color: CookTheme.tint, fontSize: 14),
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(
                _error!,
                style: const TextStyle(color: CookTheme.error, fontSize: 14),
              ),
            ],
            if (showChoiceRow)
              _choiceRow(
                primary: (readyToStart || _loading || _awaitingFirst) ? 'Start' : 'Load',
                onPrimary: (readyToStart || _loading || _awaitingFirst)
                    ? ((readyToStart && !_starting && !commandsOff) ? _start : null)
                    : ((_loading || !s.connected || commandsOff) ? null : _load),
              ),
            const SizedBox(height: 16),
            for (var i = 0; i < lines.length; i++) ...[
              KeyedSubtree(
                key: i == activeStep ? _activeStepKey : null,
                child: _stepTile(
                  i,
                  lines[i],
                  key: ValueKey('recipe-step-$i'),
                  tappable: running && _onController && i >= activeStep,
                  complete: i < doneBelow,
                  pendingSkip: running &&
                      i > activeStep &&
                      i < 48 &&
                      (s.recipeSkipMask & (1 << i)) != 0,
                  active: i == activeStep,
                  remainingS: i == activeStep ? _shownS : -1,
                  waitTemp:
                      i == activeStep && s.recipeWaitTemp && !s.recipeSuspended,
                  suspended: i == activeStep && s.recipeSuspended,
                  chamberF: s.chamberF,
                  setpointF: s.setpointF,
                  unitsFahrenheit: s.unitsFahrenheit,
                  probe: _probeOnStep(i, lines, s),
                ),
              ),
              if (i != lines.length - 1) const SizedBox(height: 8),
            ],
            if (!showChoiceRow) _editPills(running),
          ],
        ),
      ),
    );
  }

  Widget _stepTile(
    int index,
    String line, {
    Key? key,
    required bool tappable,
    required bool complete,
    required bool pendingSkip,
    required bool active,
    required int remainingS,
    bool waitTemp = false,
    bool suspended = false,
    double? chamberF,
    double setpointF = 0,
    bool unitsFahrenheit = true,
    _StepProbe? probe,
  }) {
    final canSkip = tappable && active && (_demoOn || !widget.link.controlLocked);
    final tile = _step(
      index + 1,
      line,
      complete: complete,
      pendingSkip: pendingSkip,
      active: active,
      remainingS: remainingS,
      waitTemp: waitTemp,
      suspended: suspended,
      chamberF: chamberF,
      setpointF: setpointF,
      unitsFahrenheit: unitsFahrenheit,
      probe: probe,
      onSkip: canSkip ? () => _askStep(index) : null,
    );
    if (!tappable) return KeyedSubtree(key: key, child: tile);
    if (!_demoOn && widget.link.controlLocked) {
      return KeyedSubtree(key: key, child: tile);
    }
    return GestureDetector(key: key, onTap: () => _askStep(index), child: tile);
  }

  Widget _step(
    int n,
    String line, {
    required bool complete,
    required bool pendingSkip,
    required bool active,
    required int remainingS,
    bool waitTemp = false,
    bool suspended = false,
    double? chamberF,
    double setpointF = 0,
    bool unitsFahrenheit = true,
    _StepProbe? probe,
    VoidCallback? onSkip,
  }) {
    final status = !active
        ? ''
        : suspended && remainingS < 0
            ? 'Paused'
            : waitTemp
                ? 'Waiting for target temperature'
                : (remainingS >= 0 ? _left(remainingS) : 'Running');
    final nowText = chamberF == null
        ? '--'
        : TempUnits.format(chamberF, unitsFahrenheit);
    final targetText = TempUnits.format(setpointF, unitsFahrenheit);
    return Container(
      decoration: BoxDecoration(
        color: CookTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active
              ? CookTheme.tint
              : (pendingSkip ? CookTheme.muted : Colors.transparent),
          width: 2,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            complete ? Icons.check_box : Icons.check_box_outline_blank,
            color: complete || active ? CookTheme.tint : CookTheme.muted,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (active) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Active step',
                              style: TextStyle(
                                color: CookTheme.tint,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              status,
                              style: TextStyle(
                                color: CookTheme.tint,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (probe != null) ...[
                        const SizedBox(width: 8),
                        _waitReadout(probe.label, probe.value, probe.color),
                      ],
                    ],
                  ),
                  if (waitTemp) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 16,
                      runSpacing: 2,
                      children: [
                        _waitReadout('Now', nowText, CookTheme.chamberYellow),
                        _waitReadout('Target', targetText, CookTheme.graphSetLine),
                      ],
                    ),
                  ],
                ],
                if (!waitTemp)
                  Padding(
                    padding: EdgeInsets.only(top: active ? 6 : 0),
                    child: Text(
                      '$n  $line',
                      style: TextStyle(
                        color: complete || pendingSkip
                            ? CookTheme.muted
                            : CookTheme.fg,
                        fontSize: 15,
                        height: 1.35,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                if (probe != null && !active)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _waitReadout(probe.label, probe.value, probe.color),
                  ),
                if (onSkip != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: RecipeSkipPill(
                        onPressed: onSkip,
                        foreground: CookTheme.tint,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _waitReadout(String label, String value, Color valueColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: CookTheme.muted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: TextStyle(
            color: valueColor,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _StepProbe {
  const _StepProbe({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;
}
