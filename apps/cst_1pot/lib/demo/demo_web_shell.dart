import 'dart:async';

import 'package:flutter/material.dart';

import '../all_temps_vps_sync.dart';
import '../cook_theme.dart';
import '../esphome_link.dart';
import '../screens/home_screen.dart';
import '../screens/recipe_overview_screen.dart';
import '../screens/sessions_tab_screen.dart';
import '../screens/temps_tab_screen.dart';
import '../temps_presentation.dart';
import '../widgets/shell_bottom_nav.dart';
import '../widgets/shell_grill_status_bar.dart';
import 'demo_cook.dart';

/// Website demo shell: Control, Temps, and Recipes on a simulated cook.
/// Settings stays on the bar and does not open (same as portal Live), so there
/// is no connect, pairing, sign-in, controller, Wi-Fi, firmware, or demo-off path.
class DemoWebShell extends StatefulWidget {
  const DemoWebShell({
    super.key,
    required this.link,
    required this.demo,
    this.initialScreen = '',
  });

  final EsphomeLink link;
  final DemoCook demo;

  /// From `?screen=` on the page URL.
  final String initialScreen;

  @override
  State<DemoWebShell> createState() => _DemoWebShellState();
}

class _DemoWebShellState extends State<DemoWebShell> {
  static const _settingsTab = 3;

  int _tab = 0;
  bool _tempsList = false;
  bool _tempsHoldHintShown = false;
  /// Non-null when `?screen=` forces List (`true`) or Graphs (`false`).
  /// Plain `temps` leaves this null so the stored preference is used.
  bool? _forcedTempsList;
  final _recipesNavKey = GlobalKey<NavigatorState>();

  /// Never started, and its fetcher answers with nothing, so Temps never
  /// reaches the portal. The simulated cook supplies every reading.
  final AllTempsVpsSync _noSync = AllTempsVpsSync()..fetcher = (_) async => null;

  @override
  void initState() {
    super.initState();
    _applyInitialScreen(widget.initialScreen);
    if (_forcedTempsList != null) {
      unawaited(TempsPresentationStore.saveList(_forcedTempsList!));
    } else {
      unawaited(_loadTempsPresentation());
    }
    if (_tab == 1) _maybeShowTempsHoldHint();
    widget.demo.recipeAlertSeq.addListener(_onDemoRecipeAlert);
  }

  @override
  void dispose() {
    widget.demo.recipeAlertSeq.removeListener(_onDemoRecipeAlert);
    super.dispose();
  }

  void _onDemoRecipeAlert() {
    final text = widget.demo.recipeAlertText.trim();
    if (text.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// One-time web-demo hint. Long-press the bottom-nav Temps tab (the
  /// chevron under it) to open Graphs / List; `_openTempsMenu` in
  /// shell_bottom_nav.dart. Probe pills have a separate hold-for-options.
  void _maybeShowTempsHoldHint() {
    if (_tempsHoldHintShown || _tab != 1) return;
    _tempsHoldHintShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: const Text(
            'Tip: press and hold the Temps tab (the ▾ under it) to switch between Graphs and List.\nHold a probe button for its options.',
            style: TextStyle(
              color: Color(0xFFFFBF47),
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          ),
          duration: const Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1D150E),
        ),
      );
    });
  }

  Future<void> _loadTempsPresentation() async {
    if (_forcedTempsList != null) return;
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
    _maybeShowTempsHoldHint();
  }

  void _applyInitialScreen(String screen) {
    switch (screen) {
      case 'smoke':
      case 'control-smoke':
        widget.demo.setCookMode('Smoke');
        _tab = 0;
      case 'temps':
        _tab = 1;
      case 'temps-graph':
        _tab = 1;
        _tempsList = false;
        _forcedTempsList = false;
      case 'temps-all':
      case 'temps-list':
        _tab = 1;
        _tempsList = true;
        _forcedTempsList = true;
      case 'recipes':
        _tab = 2;
      case 'recipe-brisket':
        _tab = 2;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final nav = _recipesNavKey.currentState;
          if (nav == null) return;
          unawaited(
            nav.push<void>(
              MaterialPageRoute(
                builder: (_) => RecipeOverviewScreen(
                  recipe: DemoCook.recipes.recipes.first,
                  link: widget.link,
                  demo: widget.demo,
                ),
              ),
            ),
          );
        });
      default:
        _tab = 0;
    }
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
                    onOpenConnect: null,
                    onReconfigure: () {},
                  ),
                  TempsTabScreen(
                    link: widget.link,
                    demo: widget.demo,
                    vpsSync: _noSync,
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
                        onRecipeStarted: () => setState(() => _tab = 0),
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
                      onSelected: (i) {
                        if (i == _settingsTab) return;
                        setState(() => _tab = i);
                        if (i == 1) _maybeShowTempsHoldHint();
                      },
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
