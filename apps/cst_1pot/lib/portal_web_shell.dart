import 'dart:async';

import 'package:flutter/material.dart';

import 'all_temps_vps_sync.dart';
import 'cook_theme.dart';
import 'demo/demo_cook.dart';
import 'esphome_link.dart';
import 'models/device_state.dart';
import 'portal_api.dart';
import 'screens/home_screen.dart';
import 'screens/recipe_overview_screen.dart';
import 'screens/sessions_tab_screen.dart';
import 'screens/temps_tab_screen.dart';
import 'temps_presentation.dart';
import 'widgets/shell_bottom_nav.dart';
import 'widgets/shell_grill_status_bar.dart';

/// Portal Live: the phone Control screen, plus Temps and Recipes.
/// Settings stays on the bar and does not open. Cook commands stay off.
class PortalWebShell extends StatefulWidget {
  const PortalWebShell({
    super.key,
    required this.link,
    required this.demo,
  });

  final EsphomeLink link;
  final DemoCook demo;

  @override
  State<PortalWebShell> createState() => _PortalWebShellState();
}

class _PortalWebShellState extends State<PortalWebShell> {
  static const _settingsTab = 3;

  int _tab = 0;
  bool _tempsList = false;
  final _recipesNavKey = GlobalKey<NavigatorState>();
  final AllTempsVpsSync _vpsSync = AllTempsVpsSync();
  String _recipeFollowOpenId = '';
  var _recipeFollowOpening = false;

  @override
  void initState() {
    super.initState();
    _vpsSync.start();
    widget.link.state.addListener(_onRecipeState);
    unawaited(_loadTempsPresentation());
  }

  Future<void> _loadTempsPresentation() async {
    final list = await TempsPresentationStore.loadList();
    if (!mounted) return;
    setState(() => _tempsList = list);
  }

  void _chooseTempsPresentation(bool list) {
    setState(() {
      _tempsList = list;
      _tab = 1;
    });
    unawaited(TempsPresentationStore.saveList(list));
  }

  @override
  void dispose() {
    widget.link.state.removeListener(_onRecipeState);
    _vpsSync.stop();
    super.dispose();
  }

  void _selectTab(int i) {
    if (i == _settingsTab) return;
    setState(() => _tab = i);
  }

  static bool _recipeFollowActive(String status) {
    final s = status.trim().toLowerCase();
    return s == 'running' || s == 'done' || s == 'completed';
  }

  void _onRecipeState() {
    if (!mounted) return;
    final s = widget.link.state.value;
    final status = s.recipeStatus.trim();
    if (_recipeFollowActive(status)) {
      unawaited(_openRecipeOverview(s));
      return;
    }
    if (status.isEmpty || status == 'idle' || status.toLowerCase() == 'cancelled') {
      _recipeFollowOpenId = '';
    }
  }

  Future<void> _openRecipeOverview(DeviceState s) async {
    final id = s.recipeId.trim();
    if (id.isEmpty || _recipeFollowOpening) return;
    if (_recipeFollowOpenId == id && RecipeOverviewScreen.openPages > 0) return;

    _recipeFollowOpening = true;
    _recipeFollowOpenId = id;
    setState(() => _tab = 2);

    final name = s.recipeWaitingName.trim().isNotEmpty
        ? s.recipeWaitingName.trim()
        : 'Recipe';
    var recipe = PortalRecipe(id: id, name: name, lines: const []);
    try {
      final list = await PortalApi().fetchRecipes();
      if (list.signedIn && list.error == null) {
        for (final r in list.recipes) {
          if (r.id == id) {
            recipe = r;
            break;
          }
        }
      }
    } catch (_) {}

    if (!mounted) {
      _recipeFollowOpening = false;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recipeFollowOpening = false;
      if (!mounted) return;
      final nav = _recipesNavKey.currentState;
      if (nav == null) return;
      if (RecipeOverviewScreen.openPages > 0) return;
      unawaited(
        nav.push<void>(
          MaterialPageRoute(
            settings: RouteSettings(name: 'recipe:$id'),
            builder: (_) => RecipeOverviewScreen(
              recipe: recipe,
              link: widget.link,
            ),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CookTheme.bgTop,
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  HomeScreen(
                    link: widget.link,
                    demo: widget.demo,
                    vpsSync: _vpsSync,
                    onOpenConnect: null,
                    onReconfigure: () {},
                  ),
                  TempsTabScreen(
                    link: widget.link,
                    demo: widget.demo,
                    vpsSync: _vpsSync,
                    visible: _tab == 1,
                    listView: _tempsList,
                  ),
                  Navigator(
                    key: _recipesNavKey,
                    onGenerateRoute: (settings) => MaterialPageRoute<void>(
                      settings: settings,
                      builder: (_) => SessionsTabScreen(
                        link: widget.link,
                        demo: widget.demo,
                      ),
                    ),
                  ),
                  const SizedBox.shrink(),
                ],
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: ColoredBox(
                color: CookTheme.card,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_tab != 1)
                      ShellGrillStatusBar(
                        link: widget.link,
                        demo: widget.demo,
                        onTap: null,
                      ),
                    ShellBottomNav(
                      index: _tab,
                      disabled: const {_settingsTab},
                      tempsList: _tempsList,
                      onTempsPresentation: _chooseTempsPresentation,
                      onSelected: _selectTab,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
