import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../all_temps_palette.dart';
import '../app_setup_store.dart';
import '../controller_registry.dart';
import '../cook_theme.dart';
import '../esphome_link.dart';
import '../portal_api.dart';
import '../recipe_form.dart';
import '../widgets/recipe_text_pill.dart';

/// Create or modify one account recipe. The fields match the portal editor.
class RecipeEditorScreen extends StatefulWidget {
  const RecipeEditorScreen({super.key, this.recipe, this.link});

  /// Null starts a new recipe. Otherwise the saved steps are loaded.
  final PortalRecipe? recipe;

  /// Live probe names for the jack list. Null keeps P1–P4.
  final EsphomeLink? link;

  static int openCount = 0;

  /// True while an open editor has edits that have not been saved.
  static bool unsavedEdits = false;

  @override
  State<RecipeEditorScreen> createState() => _RecipeEditorScreenState();
}

class _RecipeEditorScreenState extends State<RecipeEditorScreen>
    with WidgetsBindingObserver {
  final _api = PortalApi();
  final _name = TextEditingController();
  final _nameKey = GlobalKey();
  final _stepKeys = <RecipeStepDraft, GlobalKey>{};
  final _steps = <RecipeStepDraft>[];

  PortalRecipe? _recipe;
  RecipeFormProblem? _problem;
  var _saving = false;
  var _listChanged = false;
  String? _portalAccount;

  /// How far the keyboard actually covers this page. The editor sits above
  /// the tab bar, so the screen inset is taller than the gap on this page.
  double _keyboardOverlap = 0;
  int? _focusedStep;
  RecipeStepDraft? _added;
  List<String> _probeNames = const ['', '', '', ''];
  List<String> _savedProbeNames = const ['', '', '', ''];

  @override
  void initState() {
    super.initState();
    _recipe = widget.recipe;
    widget.link?.tempsLookTick.addListener(_onProbeNames);
    final live = widget.link?.probeNamesLive;
    if (live != null) _probeNames = List<String>.from(live);
    unawaited(_loadSavedProbeNames());
    _loadDrafts(_recipe);
    final bridge = PortalApi.haBridge;
    if (bridge != null) {
      unawaited(bridge.signedInAs().then((who) {
        if (mounted && who != null) setState(() => _portalAccount = who);
      }));
    }
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onFocus);
    RecipeEditorScreen.openCount++;
  }

  @override
  void dispose() {
    widget.link?.tempsLookTick.removeListener(_onProbeNames);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onFocus);
    _name.dispose();
    RecipeEditorScreen.openCount = (RecipeEditorScreen.openCount - 1).clamp(
      0,
      1 << 30,
    );
    if (RecipeEditorScreen.openCount == 0) {
      RecipeEditorScreen.unsavedEdits = false;
    }
    super.dispose();
  }

  void _onProbeNames() {
    final live = widget.link?.probeNamesLive;
    if (live == null || !mounted) return;
    if (_sameNames(_probeNames, live)) return;
    setState(() => _probeNames = List<String>.from(live));
  }

  Future<void> _loadSavedProbeNames() async {
    final id = ControllerRegistry.instance.activeDeviceId ?? '';
    Map<String, String> saved;
    try {
      saved = await AppSetupStore.loadInternalProbeNames(id);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final next = [
      for (var i = 1; i <= 4; i++) saved['local:meat$i'] ?? '',
    ];
    if (_sameNames(_savedProbeNames, next)) return;
    setState(() => _savedProbeNames = next);
  }

  bool _sameNames(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String _probeNameAt(int jack) {
    String pick(List<String> list) {
      if (jack < 1 || jack > list.length) return '';
      return list[jack - 1];
    }
    final live = sanitizeControllerProbeName(pick(_probeNames));
    if (live != null) return live;
    return pick(_savedProbeNames);
  }

  List<String> get _probeNameList => [
        for (var jack = 1; jack <= 4; jack++) _probeNameAt(jack),
      ];

  void _noteEdit() {
    RecipeEditorScreen.unsavedEdits = true;
    if (_listChanged) return;
    setState(() => _listChanged = true);
  }

  @override
  void didChangeMetrics() {
    _syncKeyboardOverlap();
  }

  void _onFocus() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    int? step;
    if (ctx != null) {
      step = ctx.findAncestorStateOfType<_StepCardState>()?.widget.index;
    }
    if (step == _focusedStep || !mounted) return;
    setState(() => _focusedStep = step);
  }

  void _syncKeyboardOverlap() {
    if (!mounted) return;
    final mq = MediaQuery.of(context);
    final inset = mq.viewInsets.bottom;
    final box = context.findRenderObject() as RenderBox?;
    var overlap = 0.0;
    if (inset > 0 && box != null && box.hasSize && box.attached) {
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      final keyboardTop = mq.size.height - inset;
      overlap = (bottom - keyboardTop).clamp(0.0, inset);
    }
    if ((overlap - _keyboardOverlap).abs() < 1) return;
    setState(() => _keyboardOverlap = overlap);
  }

  void _loadDrafts(PortalRecipe? recipe) {
    _name.text = recipe?.name ?? '';
    _steps
      ..clear()
      ..addAll(
        (recipe == null || recipe.steps.isEmpty)
            ? [RecipeStepDraft.startup(_name.text), RecipeStepDraft()]
            : recipe.steps.map(RecipeStepDraft.fromStored),
      );
    if (_steps.isEmpty || !isStartupNotifyMessage(_steps.first.message)) {
      _steps.insert(0, RecipeStepDraft.startup(_name.text));
    }
  }

  void _syncStartupMessage() {
    if (_steps.isEmpty) return;
    final first = _steps.first;
    if (first.action != 'notify') return;
    final next = startupNotifyMessage(_name.text);
    if (first.message == next) return;
    if (first.message.isNotEmpty && !isStartupNotifyMessage(first.message)) return;
    first.message = next;
  }

  GlobalKey _keyFor(RecipeStepDraft step) {
    return _stepKeys.putIfAbsent(step, GlobalKey.new);
  }

  void _reveal(RecipeFormProblem problem) {
    setState(() => _problem = problem);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      BuildContext? target = _nameKey.currentContext;
      final step = problem.step;
      if (problem.field != 'name' && step != null && step >= 1 && step <= _steps.length) {
        target = _keyFor(_steps[step - 1]).currentContext;
      }
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: 0.15,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
  }

  bool _fieldBad(int index, String field) {
    final problem = _problem;
    if (problem == null || problem.step != index + 1) return false;
    final named = problem.field;
    if (named == field) return true;
    const duration = {'dur_h', 'dur_m', 'dur_s', 'duration'};
    return duration.contains(named) && duration.contains(field);
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = validateRecipeForm(_name.text, _steps);
    if (problem != null) {
      _reveal(problem);
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    final body = [for (final step in _steps) step.toFormMap()];
    final name = _name.text.trim();
    final current = _recipe;
    final result = current == null
        ? await _api.createRecipe(name, body)
        : await _api.updateRecipe(current.id, name, body);
    if (!mounted) return;
    if (!result.ok) {
      setState(() => _saving = false);
      _reveal(
        RecipeFormProblem(
          message: result.message ?? 'Could not save the recipe.',
          step: result.step,
          field: result.field,
        ),
      );
      return;
    }
    Navigator.of(context).pop(result.recipe);
  }

  Future<void> _duplicate() async {
    final id = _recipe?.id;
    if (id == null || _saving) return;
    setState(() => _saving = true);
    final result = await _api.duplicateRecipe(id);
    if (!mounted) return;
    if (!result.ok || result.recipe == null) {
      setState(() {
        _saving = false;
        _problem = RecipeFormProblem(
          message: result.message ?? 'Could not duplicate the recipe.',
        );
      });
      return;
    }
    setState(() {
      _saving = false;
      _recipe = result.recipe;
      _listChanged = true;
      RecipeEditorScreen.unsavedEdits = true;
      _problem = null;
      _loadDrafts(result.recipe);
    });
  }

  Future<void> _delete() async {
    final id = _recipe?.id;
    if (id == null || _saving) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: const Text('Delete this recipe?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _saving = true);
    final err = await _api.deleteRecipe(id);
    if (!mounted) return;
    if (err != null && !portalRecipeAlreadyGone(err)) {
      setState(() {
        _saving = false;
        _problem = RecipeFormProblem(message: err);
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  void _addStep() {
    if (_steps.length >= 48) {
      _reveal(const RecipeFormProblem(message: 'steps must be a list of 1..48 items'));
      return;
    }
    _noteEdit();
    setState(() => _steps.add(RecipeStepDraft()));
  }

  void _insert(int index) {
    if (_steps.length >= 48) {
      _reveal(const RecipeFormProblem(message: 'steps must be a list of 1..48 items'));
      return;
    }
    _noteEdit();
    final added = RecipeStepDraft();
    setState(() {
      _steps.insert(index, added);
      _added = added;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _keyFor(added).currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0.15, duration: const Duration(milliseconds: 250));
      }
    });
  }

  String get _title {
    final recipe = _recipe;
    if (recipe == null) return 'New recipe';
    return '${recipe.kindLabel} · ${recipe.name}';
  }

  @override
  Widget build(BuildContext context) {
    final recipe = _recipe;
    final stamp = recipe?.modifiedLabel ?? '';
    final timeline = recipeTimeline(_steps);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncKeyboardOverlap());
    final keyboardOpen = _keyboardOverlap > 0;
    return PopScope(
      canPop: !_listChanged,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(true);
      },
      child: Scaffold(
        backgroundColor: CookTheme.bgTop,
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          backgroundColor: CookTheme.bgTop,
          foregroundColor: CookTheme.fg,
          elevation: 0,
          title: Text(_title, style: TextStyle(color: CookTheme.fg, fontSize: 17)),
        ),
        body: DecoratedBox(
          decoration: BoxDecoration(gradient: CookTheme.pageGradient),
          child: Column(
            children: [
              Expanded(
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(viewInsets: EdgeInsets.zero),
                  child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (stamp.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Last modified $stamp',
                    style: TextStyle(color: CookTheme.muted, fontSize: 13),
                  ),
                ),
              if (_portalAccount != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Signed in to the Online portal as $_portalAccount',
                    style: TextStyle(color: CookTheme.muted, fontSize: 13),
                  ),
                ),
              TextField(
                key: _nameKey,
                controller: _name,
                maxLength: 128,
                style: TextStyle(color: CookTheme.fg),
                decoration: _decoration('Name', invalid: _problem?.field == 'name'),
                onChanged: (_) {
                  setState(() {
                    if (_problem?.field == 'name') _problem = null;
                    _syncStartupMessage();
                  });
                  _noteEdit();
                },
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < _steps.length; i++)
                Stack(
                  key: _keyFor(_steps[i]),
                  clipBehavior: Clip.none,
                  children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _StepCard(
                    draft: _steps[i],
                    index: i,
                    previousSummary: i == 0 ? null : previousStepSummary(_steps[i - 1]),
                    fieldBad: (field) => _fieldBad(i, field),
                    onChanged: () {
                      _noteEdit();
                      setState(() {});
                    },
                    onRemove: () {
                      _noteEdit();
                      setState(() => _steps.removeAt(i));
                    },
                    added: identical(_added, _steps[i]),
                    probeNames: _probeNameList,
                    onInsertBefore: () => _insert(i),
                    onInsertAfter: () => _insert(i + 1),
                  ),
                ),
                    if (i > 0)
                      const Positioned(
                        top: -6,
                        left: 0,
                        right: 0,
                        child: ColoredBox(
                          color: Color(0xFFEAB308),
                          child: SizedBox(height: 2),
                        ),
                      ),
                  ],
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: _saving ? null : _addStep, child: const Text('Add step')),
              ),
              const SizedBox(height: 8),
              Text(
                'Timeline preview',
                style: TextStyle(color: CookTheme.fg, fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < timeline.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${i + 1}. ${timeline[i]}',
                    style: TextStyle(color: CookTheme.muted, fontSize: 14, height: 1.35),
                  ),
                ),
              if (recipe != null) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _saving ? null : () => unawaited(_duplicate()),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: CookTheme.fg,
                    side: BorderSide(color: CookTheme.separator),
                    minimumSize: const Size.fromHeight(46),
                  ),
                  child: const Text('Duplicate'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _saving ? null : () => unawaited(_delete()),
                  child: Text('Delete', style: TextStyle(color: CookTheme.error)),
                ),
              ],
            ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: _keyboardOverlap),
                child: _editorBar(keyboardOpen),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _cancel() {
    Navigator.of(context).pop(_listChanged);
  }

  Widget _editorBar(bool keyboardOpen) {
    final step = _focusedStep;
    final draft = step != null && step >= 0 && step < _steps.length ? _steps[step] : null;
    final showChecks = keyboardOpen && draft != null;
    return Material(
      color: CookTheme.card,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_problem != null) ...[
              Text(
                _problem!.message,
                style: TextStyle(color: CookTheme.error, fontSize: 14, height: 1.35),
              ),
              const SizedBox(height: 8),
            ],
            if (showChecks) ...[
              _keypadCheck(
                label: 'Enabled',
                value: draft.enabled,
                onChanged: (v) => setState(() => draft.enabled = v),
              ),
              if (draft.action != 'notify') ...[
                _keypadCheck(
                  label: 'Notify when step starts',
                  value: draft.notifyStart,
                  onChanged: (v) => setState(() => draft.notifyStart = v),
                ),
                _keypadCheck(
                  label: 'Notify when step completes',
                  value: draft.notifyDone,
                  onChanged: (v) => setState(() => draft.notifyDone = v),
                ),
              ],
              const SizedBox(height: 4),
            ],
            Row(
              children: [
                Expanded(
                  child: RecipeTextPill(
                    label: 'Cancel',
                    cancel: true,
                    large: true,
                    onPressed: _saving ? null : _cancel,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: RecipeTextPill(
                    label: _saving ? 'Saving...' : 'Save',
                    large: true,
                    onPressed: _saving ? null : () => unawaited(_save()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _keypadCheck({
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Row(
        children: [
          Checkbox(
            value: value,
            activeColor: CookTheme.tint,
            visualDensity: VisualDensity.compact,
            onChanged: (v) => onChanged(v ?? false),
          ),
          Text(label, style: TextStyle(color: CookTheme.fg, fontSize: 15)),
        ],
      ),
    );
  }
}

class _StepCard extends StatefulWidget {
  const _StepCard({
    required this.draft,
    required this.index,
    required this.previousSummary,
    required this.fieldBad,
    required this.onChanged,
    required this.onRemove,
    required this.added,
    required this.probeNames,
    required this.onInsertBefore,
    required this.onInsertAfter,
  });

  final RecipeStepDraft draft;
  final bool added;
  final List<String> probeNames;
  final int index;
  final String? previousSummary;
  final bool Function(String field) fieldBad;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final VoidCallback onInsertBefore;
  final VoidCallback onInsertAfter;

  @override
  State<_StepCard> createState() => _StepCardState();
}

class _StepCardState extends State<_StepCard> {
  late final TextEditingController _setpoint;
  late final TextEditingController _durH;
  late final TextEditingController _durM;
  late final TextEditingController _durS;
  late final TextEditingController _chamber;
  late final TextEditingController _probeTemp;
  late final TextEditingController _message;

  @override
  void initState() {
    super.initState();
    final d = widget.draft;
    _setpoint = TextEditingController(text: d.setpointF);
    _durH = TextEditingController(text: d.durH);
    _durM = TextEditingController(text: d.durM);
    _durS = TextEditingController(text: d.durS);
    _chamber = TextEditingController(text: d.chamberTempF);
    _probeTemp = TextEditingController(text: d.probeTempF);
    _message = TextEditingController(text: d.message);
  }

  @override
  void didUpdateWidget(covariant _StepCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.draft.message != _message.text) {
      _message.text = widget.draft.message;
    }
  }

  @override
  void dispose() {
    _setpoint.dispose();
    _durH.dispose();
    _durM.dispose();
    _durS.dispose();
    _chamber.dispose();
    _probeTemp.dispose();
    _message.dispose();
    super.dispose();
  }

  void _touch(void Function() apply) {
    apply();
    widget.onChanged();
  }

  void _setAction(String? value) {
    if (value == null) return;
    widget.draft.action = value;
    if (value == 'notify' && _message.text.trim().isEmpty) {
      final summary = widget.previousSummary?.trim() ?? '';
      if (summary.isNotEmpty) {
        final text = summary.length > 160 ? summary.substring(0, 160) : summary;
        _message.text = text;
        widget.draft.message = text;
      }
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    final cook = d.action == 'heat' || d.action == 'smoke';
    final waitTime = d.action == 'wait_time';
    final waitTemp = d.action == 'wait_temp';
    final notify = d.action == 'notify';
    final showDuration = waitTime || (cook && d.untilKind == 'duration_min');
    final showProbe = waitTemp || (cook && d.untilKind == 'probe');
    const addedColor = Color(0xFF22D3EE);
    const checkColor = Color(0xFF22D3EE);
    final actionMenu = _menu(
      label: 'Action',
      value: d.action,
      items: const [
        ('smoke', 'Smoke'),
        ('heat', 'Heat'),
        ('wait_time', 'Wait for time'),
        ('wait_temp', 'Wait for temperature'),
        ('off', 'Off'),
        ('notify', 'Notify'),
      ],
      onChanged: _setAction,
    );
    return Opacity(
      opacity: d.enabled ? 1 : 0.45,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: widget.added ? addedColor : CookTheme.separator,
            width: widget.added ? 2 : 1,
          ),
        ),
        child: Material(
        color: CookTheme.card,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.added ? 'Step ${widget.index + 1}  Added' : 'Step ${widget.index + 1}',
                      style: TextStyle(
                        color: widget.added ? addedColor : CookTheme.fg,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Checkbox(
                    value: d.enabled,
                    activeColor: checkColor,
                    visualDensity: VisualDensity.compact,
                    onChanged: (v) => _touch(() => d.enabled = v ?? true),
                  ),
                  Text('Enabled', style: TextStyle(color: CookTheme.fg, fontSize: 15)),
                ],
              ),
              const SizedBox(height: 8),
              if (d.action == 'heat')
                _pair(
                  actionMenu,
                  _number(
                    controller: _setpoint,
                    label: 'Setpoint (°F)',
                    invalid: widget.fieldBad('setpoint_f'),
                    onChanged: (v) => _touch(() => d.setpointF = v),
                  ),
                )
              else if (d.action == 'smoke')
                _pair(
                  actionMenu,
                  _menu(
                    label: 'Smoke level',
                    value: const {'1', '2', '3', '4', '5', 'Adaptive'}.contains(d.smokeLevel)
                        ? d.smokeLevel
                        : '3',
                    invalid: widget.fieldBad('smoke_level'),
                    items: const [
                      ('1', '1'),
                      ('2', '2'),
                      ('3', '3'),
                      ('4', '4'),
                      ('5', '5'),
                      ('Adaptive', 'Adaptive'),
                    ],
                    onChanged: (v) => _touch(() => d.smokeLevel = v ?? '3'),
                  ),
                )
              else
                actionMenu,
              if (cook) ...[
                const SizedBox(height: 8),
                _menu(
                  label: 'Until',
                  value: d.untilKind,
                  items: const [
                    ('duration_min', 'Duration'),
                    ('chamber_temp_f', 'Chamber temp'),
                    ('probe', 'Controller probe'),
                  ],
                  onChanged: (v) => _touch(() => d.untilKind = v ?? 'duration_min'),
                ),
              ],
              if (showDuration) ...[
                const SizedBox(height: 8),
                Text(
                  waitTime ? 'Time' : 'Duration',
                  style: TextStyle(color: CookTheme.muted, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    _durationBox(_durH, 'h', 'dur_h', (v) => d.durH = v),
                    const SizedBox(width: 8),
                    _durationBox(_durM, 'm', 'dur_m', (v) => d.durM = v),
                    const SizedBox(width: 8),
                    _durationBox(_durS, 's', 'dur_s', (v) => d.durS = v),
                  ],
                ),
              ],
              if (cook && d.untilKind == 'chamber_temp_f') ...[
                const SizedBox(height: 8),
                _number(
                  controller: _chamber,
                  label: 'Chamber (°F)',
                  invalid: widget.fieldBad('chamber_temp_f'),
                  onChanged: (v) => _touch(() => d.chamberTempF = v),
                ),
              ],
              if (showProbe) ...[
                const SizedBox(height: 8),
                _pair(
                  _menu(
                    fieldKey: ValueKey(widget.probeNames.join('|')),
                    label: 'Controller probe',
                    value: const {'1', '2', '3', '4'}.contains(d.probeIndex) ? d.probeIndex : '1',
                    invalid: widget.fieldBad('probe_index'),
                    items: [
                      for (var jack = 1; jack <= 4; jack++)
                        ('$jack', recipeProbeChoiceLabel(jack, widget.probeNames)),
                    ],
                    onChanged: (v) => _touch(() => d.probeIndex = v ?? '1'),
                  ),
                  _number(
                    controller: _probeTemp,
                    label: 'Temp (°F)',
                    invalid: widget.fieldBad('probe_temp_f'),
                    onChanged: (v) => _touch(() => d.probeTempF = v),
                  ),
                ),
              ],
              if (notify) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _message,
                  maxLength: 160,
                  minLines: 2,
                  maxLines: 4,
                  style: TextStyle(color: CookTheme.fg),
                  decoration: _decoration(
                    'Message',
                    invalid: widget.fieldBad('notify_message'),
                  ).copyWith(hintText: 'Message for the notification'),
                  onChanged: (v) => _touch(() => d.message = v),
                ),
              ],
              if (notify || waitTemp)
                _checkRow(
                  'Wait for user input before continuing',
                  d.waitUser,
                  (v) => _touch(() => d.waitUser = v),
                ),
              if (d.action == 'heat')
                _checkRow(
                  'Wait for target temp before starting',
                  d.waitTarget,
                  (v) => _touch(() => d.waitTarget = v),
                ),
              if (!notify) ...[
                _checkRow(
                  'Notify when step starts',
                  d.notifyStart,
                  (v) => _touch(() => d.notifyStart = v),
                ),
                _checkRow(
                  'Notify when step completes',
                  d.notifyDone,
                  (v) => _touch(() => d.notifyDone = v),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _stepButton('+ Before', checkColor, widget.onInsertBefore)),
                  const SizedBox(width: 8),
                  Expanded(child: _stepButton('+ After', checkColor, widget.onInsertAfter)),
                  const SizedBox(width: 8),
                  Expanded(child: _deleteButton()),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _pair(Widget left, Widget right) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: left),
        const SizedBox(width: 10),
        Expanded(child: right),
      ],
    );
  }

  Widget _checkRow(String label, bool value, ValueChanged<bool> onChanged) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: CookTheme.fg, fontSize: 15)),
        ),
        Checkbox(
          value: value,
          activeColor: const Color(0xFF22D3EE),
          visualDensity: VisualDensity.compact,
          onChanged: (v) => onChanged(v ?? false),
        ),
      ],
    );
  }

  Widget _stepButton(String label, Color color, VoidCallback onPressed, {IconData? icon}) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(color: color, width: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        minimumSize: const Size(0, 44),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _deleteButton() {
    const color = CookTheme.error;
    return OutlinedButton(
      onPressed: widget.onRemove,
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: const BorderSide(color: color, width: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        minimumSize: const Size(0, 44),
      ),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.delete_outline, size: 16, color: color),
          Text(
            'Delete',
            style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600, height: 1.1),
          ),
        ],
      ),
    );
  }

  Widget _durationBox(
    TextEditingController controller,
    String suffix,
    String field,
    void Function(String value) apply,
  ) {
    return Expanded(
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: TextStyle(color: CookTheme.fg),
        decoration: _decoration(suffix, invalid: widget.fieldBad(field)),
        onChanged: (v) => _touch(() => apply(v)),
      ),
    );
  }
}

Widget _menu({
  Key? fieldKey,
  required String label,
  required String value,
  required List<(String, String)> items,
  required ValueChanged<String?> onChanged,
  bool invalid = false,
}) {
  return DropdownButtonFormField<String>(
    key: fieldKey,
    initialValue: value,
    isExpanded: true,
    dropdownColor: CookTheme.card,
    style: TextStyle(color: CookTheme.fg, fontSize: 16),
    decoration: _decoration(label, invalid: invalid),
    items: [
      for (final item in items)
        DropdownMenuItem(value: item.$1, child: Text(item.$2)),
    ],
    onChanged: onChanged,
  );
}

Widget _number({
  required TextEditingController controller,
  required String label,
  required ValueChanged<String> onChanged,
  bool invalid = false,
}) {
  return TextField(
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
    style: TextStyle(color: CookTheme.fg),
    decoration: _decoration(label, invalid: invalid),
    onChanged: onChanged,
  );
}

InputDecoration _decoration(String label, {bool invalid = false}) {
  final side = BorderSide(color: invalid ? CookTheme.error : CookTheme.separator);
  return InputDecoration(
    labelText: label,
    counterText: '',
    labelStyle: TextStyle(color: invalid ? CookTheme.error : CookTheme.muted),
    filled: true,
    fillColor: CookTheme.tertiaryFill,
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: side),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: invalid ? CookTheme.error : CookTheme.tint, width: 1.5),
    ),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: side),
  );
}
