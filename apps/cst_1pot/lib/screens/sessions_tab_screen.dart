import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../controller_registry.dart';
import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../lan_host.dart';
import '../portal_api.dart';
import '../widgets/active_controller_plate.dart';
import '../widgets/recipe_swipe_tile.dart';
import '../widgets/recipe_text_pill.dart';
import 'example_recipe_library_screen.dart';
import 'recipe_editor_screen.dart';
import 'recipe_overview_screen.dart';

/// Recipes tab navigator. A controller change leaves any open recipe and
/// shows the list, because that recipe belongs to the previous controller.
class RecipesTabNavigator extends StatefulWidget {
  const RecipesTabNavigator({
    super.key,
    required this.link,
    required this.demo,
    required this.enablePortalRecipes,
    this.haRecipesEntryId,
    this.navigatorKey,
    this.onRecipeStarted,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final bool enablePortalRecipes;
  final String? haRecipesEntryId;
  final GlobalKey<NavigatorState>? navigatorKey;

  /// Demo Start finished. The shell opens Control.
  final VoidCallback? onRecipeStarted;

  @override
  State<RecipesTabNavigator> createState() => _RecipesTabNavigatorState();
}

class _RecipesTabNavigatorState extends State<RecipesTabNavigator> {
  final _ownNavKey = GlobalKey<NavigatorState>();
  String? _controllerId;

  GlobalKey<NavigatorState> get _navKey => widget.navigatorKey ?? _ownNavKey;

  @override
  void initState() {
    super.initState();
    _controllerId = ControllerRegistry.instance.activeDeviceId;
    ControllerRegistry.instance.addListener(_onControllers);
  }

  @override
  void dispose() {
    ControllerRegistry.instance.removeListener(_onControllers);
    super.dispose();
  }

  void _onControllers() {
    final next = ControllerRegistry.instance.activeDeviceId;
    final prev = _controllerId;
    _controllerId = next;
    if (prev == null || next == null || LanHost.deviceIdsMatch(prev, next)) {
      return;
    }
    final nav = _navKey.currentState;
    if (nav == null || !nav.canPop()) return;
    nav.popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: _navKey,
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => SessionsTabScreen(
          link: widget.link,
          demo: widget.demo,
          enablePortalRecipes: widget.enablePortalRecipes,
          haRecipesEntryId: widget.haRecipesEntryId,
          onRecipeStarted: widget.onRecipeStarted,
        ),
      ),
    );
  }
}

/// Recipes tab. The list comes from the signed-in Online portal account.
class SessionsTabScreen extends StatefulWidget {
  const SessionsTabScreen({
    super.key,
    required this.link,
    required this.demo,
    this.enablePortalRecipes = true,
    this.haRecipesEntryId,
    this.onRecipeStarted,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final bool enablePortalRecipes;
  final String? haRecipesEntryId;

  /// After a demo recipe Start. The shell switches to Control.
  final VoidCallback? onRecipeStarted;

  @override
  State<SessionsTabScreen> createState() => _SessionsTabScreenState();
}

class _SessionsTabScreenState extends State<SessionsTabScreen> {
  static const _orderKey = 'cst_recipe_list_order';

  final _api = PortalApi();
  PortalRecipeList? _list;
  var _loading = true;
  var _updating = false;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    if (widget.enablePortalRecipes || widget.haRecipesEntryId != null) {
      unawaited(_load());
    } else {
      _loading = false;
    }
    // The list is the account's list: pick up recipes added or removed
    // elsewhere without a manual refresh.
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || _updating || PortalApi.haBridge == null) return;
      if (widget.enablePortalRecipes || widget.haRecipesEntryId != null) {
        unawaited(_load());
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.haRecipesEntryId != null) {
      if (!mounted) return;
      setState(() {
        _loading = _list == null;
        _updating = true;
      });
      try {
        final list = await widget.link.fetchHaRecipes();
        if (!mounted) return;
        setState(() {
          _list = list;
          _loading = false;
          _updating = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _updating = false;
          _list = const PortalRecipeList.failed('Could not load HA recipes.');
        });
      }
      return;
    }
    if (!widget.enablePortalRecipes) return;
    if (!mounted) return;
    setState(() {
      _loading = _list == null;
      _updating = true;
    });
    try {
      final list = await _api.fetchRecipes();
      final shown = list.signedIn && list.error == null
          ? PortalRecipeList.ready(await _withSavedOrder(list.recipes))
          : list;
      if (!mounted) return;
      setState(() {
        _list = shown;
        _loading = false;
        _updating = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _updating = false;
        _list = const PortalRecipeList.failed('Could not load recipes.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.demo,
      builder: (context, _) {
        final demoOn = widget.demo.running;
        final list = demoOn
            ? DemoCook.recipes
            : (widget.haRecipesEntryId != null
                ? _list
                : (!widget.enablePortalRecipes
                    ? const PortalRecipeList.failed(
                        'Account recipes need the Online portal on the phone app. '
                        'Load and deploy recipes from the phone over local MQTT.',
                      )
                    : _list));
        final canRefresh = !demoOn &&
            (widget.enablePortalRecipes || widget.haRecipesEntryId != null);
        final canEdit = !demoOn &&
            widget.haRecipesEntryId == null &&
            widget.enablePortalRecipes;
        return _scaffold(
          list,
          loading: !demoOn && _loading,
          updating: !demoOn && _updating,
          canRefresh: !demoOn,
          showLibrary: !demoOn && list != null && list.signedIn,
          canEdit: !demoOn,
          demoOn: demoOn,
        );
      },
    );
  }

  Future<void> _openLibrary() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ExampleRecipeLibraryScreen()),
    );
    if (added == true) unawaited(_load());
  }

  Widget _libraryEntry() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: CookTheme.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => unawaited(_openLibrary()),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Text(
              'Browse example recipe library',
              style: TextStyle(
                color: CookTheme.fg,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<List<PortalRecipe>> _withSavedOrder(List<PortalRecipe> recipes) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList(_orderKey);
    if (ids == null || ids.isEmpty) return recipes;
    final byId = {for (final recipe in recipes) recipe.id: recipe};
    final ordered = <PortalRecipe>[];
    for (final id in ids) {
      final row = byId.remove(id);
      if (row != null) ordered.add(row);
    }
    ordered.addAll(byId.values);
    return ordered;
  }

  Widget _scaffold(
    PortalRecipeList? list, {
    required bool loading,
    required bool updating,
    required bool canRefresh,
    required bool showLibrary,
    required bool canEdit,
    required bool demoOn,
  }) {
    return Scaffold(
      backgroundColor: CookTheme.bgTop,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: CookTheme.pageGradient),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              ActiveControllerPlateForLink(
                link: widget.link,
                cookTheme: true,
                centered: true,
                showDeviceId: false,
                useConnectedBadgeTypography: true,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 4, 4),
                child: SizedBox(
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(
                        'Recipes',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: CookTheme.fg,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.3,
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.all(8),
                          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                          tooltip: 'Refresh recipes',
                          onPressed: !canRefresh || updating ? null : () => unawaited(_load()),
                          icon: updating
                              ? SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: CookTheme.tint,
                                  ),
                                )
                              : Icon(
                                  Icons.refresh,
                                  size: 26,
                                  color: canRefresh ? CookTheme.tint : CookTheme.muted,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (updating)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Refreshing recipes from portal',
                      style: TextStyle(color: CookTheme.muted, fontSize: 13),
                    ),
                  ),
                ),
              Expanded(
                child: RefreshIndicator(
                  color: CookTheme.tint,
                  onRefresh: _load,
                  child: _body(
                    list,
                    loading: loading,
                    showLibrary: showLibrary,
                    canEdit: canEdit,
                    demoOn: demoOn,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Demo recipes are not on the account, so nothing is sent for them.
  Future<Object?> _demoRecipeNotice() async {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Demo recipes cannot be changed.')),
      );
    }
    return false;
  }

  /// The saved recipe, true when it was deleted, or null when nothing changed.
  Future<Object?> _openEditor(PortalRecipe? recipe) async {
    final result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
        builder: (_) => RecipeEditorScreen(recipe: recipe, link: widget.link),
      ),
    );
    if (result is PortalRecipe || result == true) unawaited(_load());
    return result;
  }

  void _openOverview(PortalRecipe recipe, {required bool loadNow, required bool canEdit}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RecipeOverviewScreen(
          recipe: recipe,
          link: widget.link,
          demo: widget.demo,
          loadNow: loadNow,
          onModify: canEdit
              ? (current) => _openEditor(current)
              : (current) => _demoRecipeNotice(),
          onDelete: canEdit
              ? () => _deleteRecipe(recipe)
              : () async {
                  await _demoRecipeNotice();
                  return false;
                },
        ),
      ),
    );
  }

  Widget _newRecipeEntry() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: CookTheme.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () async {
            final result = await _openEditor(null);
            if (result is! PortalRecipe || !mounted) return;
            _openOverview(result, loadNow: false, canEdit: true);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Text(
              'New recipe',
              style: TextStyle(
                color: CookTheme.fg,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// True when the recipe is gone from the account (deleted now or already).
  Future<bool> _deleteRecipe(PortalRecipe recipe) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text('Delete ${recipe.name}? This removes it from the app and the portal.'),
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
    if (yes != true || !mounted) return false;
    final err = await _api.deleteRecipe(recipe.id);
    if (!mounted) return false;
    final gone = err == null || portalRecipeAlreadyGone(err);
    if (!gone) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Could not delete'),
          content: Text(err),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      if (mounted) unawaited(_load());
      return false;
    }
    final current = _list;
    if (current != null) {
      setState(() {
        _list = PortalRecipeList.ready(
          current.recipes.where((row) => row.id != recipe.id).toList(),
        );
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          err == null ? 'Deleted ${recipe.name}' : '${recipe.name} was already gone',
        ),
      ),
    );
    unawaited(_load());
    return true;
  }

  Widget _body(
    PortalRecipeList? list, {
    required bool loading,
    required bool showLibrary,
    required bool canEdit,
    required bool demoOn,
  }) {
    final showNew = canEdit && (list?.signedIn ?? false);
    if (loading && list == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 120),
          Center(child: CircularProgressIndicator()),
        ],
      );
    }
    if (list == null) return _message('Could not load recipes.');
    if (!list.signedIn) {
      return _message('Sign in to the Online portal to see recipes.');
    }
    if (list.error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (showLibrary) _libraryEntry(),
          if (showNew) _newRecipeEntry(),
          Text(
            list.error!,
            textAlign: TextAlign.center,
            style: TextStyle(color: CookTheme.muted, fontSize: 15, height: 1.35),
          ),
        ],
      );
    }
    if (list.recipes.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (showLibrary) _libraryEntry(),
          if (showNew) _newRecipeEntry(),
          const SizedBox(height: 48),
          Text(
            'No recipes on this account.',
            textAlign: TextAlign.center,
            style: TextStyle(color: CookTheme.muted, fontSize: 15, height: 1.35),
          ),
        ],
      );
    }
    final extra = (showLibrary ? 1 : 0) + (showNew ? 1 : 0);
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: list.recipes.length + extra,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (showLibrary && i == 0) return _libraryEntry();
        if (showNew && i == extra - 1) return _newRecipeEntry();
        final recipe = list.recipes[i - extra];
        void open() {
          _openOverview(recipe, loadNow: true, canEdit: canEdit);
        }
        final row = Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                recipe.name,
                style: TextStyle(
                  color: CookTheme.fg,
                  fontSize: 16,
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
              const SizedBox(height: 4),
              Text(
                recipe.subtitle,
                style: TextStyle(
                  color: CookTheme.muted,
                  fontSize: 13,
                  height: 1.3,
                ),
              ),
              if (demoOn &&
                  widget.demo.state.recipeId == recipe.id &&
                  widget.demo.state.recipeStatus == 'running') ...[
                const SizedBox(height: 4),
                Text(
                  'Running step ${widget.demo.state.recipeStep + 1} of ${widget.demo.state.recipeStepCount}',
                  style: TextStyle(
                    color: CookTheme.tint,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.demo.state.recipeStep >= 0 &&
                    widget.demo.state.recipeStep < recipe.lines.length)
                  Text(
                    recipe.lines[widget.demo.state.recipeStep],
                    style: TextStyle(
                      color: CookTheme.fg,
                      fontSize: 13,
                      height: 1.3,
                    ),
                  ),
              ],
            ],
          ),
        );
        if (!canEdit) {
          final card = Material(
            color: CookTheme.card,
            borderRadius: BorderRadius.circular(14),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: open,
                    child: row,
                  ),
                ),
                if (demoOn)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: RecipeTextPill(
                      label: 'Start',
                      onPressed: () {
                        widget.demo.startRecipe(recipe);
                        _openOverview(
                          recipe,
                          loadNow: false,
                          canEdit: canEdit,
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
          final leadChicken = demoOn &&
              recipe.id == 'demo-chicken' &&
              widget.demo.state.recipeId != 'demo-chicken';
          if (leadChicken) return _ChickenLead(child: card);
          return card;
        }
        return RecipeSwipeTile(
          onTap: open,
          onModify: () async {
            final result = await _openEditor(recipe);
            if (result is! PortalRecipe || !mounted) return;
            _openOverview(result, loadNow: false, canEdit: true);
          },
          onDelete: () => unawaited(_deleteRecipe(recipe)),
          child: row,
        );
      },
    );
  }

  Widget _message(String text) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 32),
      children: [
        const SizedBox(height: 80),
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: CookTheme.muted, fontSize: 15, height: 1.35),
        ),
      ],
    );
  }
}

/// Down arrows over the Chicken Start pill. Demo only, until that cook starts.
class _ChickenLead extends StatefulWidget {
  const _ChickenLead({required this.child});

  final Widget child;

  @override
  State<_ChickenLead> createState() => _ChickenLeadState();
}

class _ChickenLeadState extends State<_ChickenLead>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce;

  @override
  void initState() {
    super.initState();
    _bounce = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const cyan = Color(0xFF22D3EE);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 16),
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _bounce,
                builder: (context, _) {
                  return Transform.translate(
                    offset: Offset(0, 7 * _bounce.value),
                    child: const SizedBox(
                      width: 32,
                      height: 52,
                      child: Stack(
                        children: [
                          Positioned(
                            top: 0,
                            left: 0,
                            child: Icon(
                              Icons.keyboard_arrow_down,
                              color: cyan,
                              size: 28,
                            ),
                          ),
                          Positioned(
                            top: 12,
                            left: 0,
                            child: Icon(
                              Icons.keyboard_arrow_down,
                              color: cyan,
                              size: 28,
                            ),
                          ),
                          Positioned(
                            top: 24,
                            left: 0,
                            child: Icon(
                              Icons.keyboard_arrow_down,
                              color: cyan,
                              size: 28,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

/// Two horizontal bars, the usual reorder grip.
class _ReorderGrip extends StatelessWidget {
  const _ReorderGrip();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 22,
      height: 14,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(height: 2, color: CookTheme.muted),
          Container(height: 2, color: CookTheme.muted),
        ],
      ),
    );
  }
}
