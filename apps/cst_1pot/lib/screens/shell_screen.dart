import 'recipe_editor_screen.dart';
import 'recipe_overview_screen.dart';
import '../widgets/settings_look.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../automation_semantics.dart';
import '../cook_theme.dart';
import '../portal_api.dart';
import '../recipe_auto_follow.dart';
import '../phone_app_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../models/device_state.dart';
import '../firmware_catalog.dart';
import '../home_assistant_link.dart';
import '../all_temps_vps_sync.dart';
import '../widgets/grill_firmware_alert_banner.dart';
import '../widgets/lan_connection_banner.dart';
import '../ha_dashboard/ha_tablet_dashboard.dart';
import '../ha_dashboard/ha_tablet_metrics.dart';
import '../widgets/embed_layout.dart';
import '../widgets/shell_bottom_nav.dart';
import '../widgets/shell_grill_status_bar.dart';
import 'home_screen.dart';
import 'link_log_screen.dart';
import 'manual_ip_screen.dart';
import 'sessions_tab_screen.dart';
import 'settings/settings_controllers_screen.dart';
import 'settings/settings_nav.dart';
import 'settings/settings_tab.dart';
import '../temps_presentation.dart';
import 'temps_tab_screen.dart';
import 'tuning_screen.dart';

/// Control / Temps / Sessions / Settings with bottom navigation.
class ShellScreen extends StatefulWidget {
  const ShellScreen({
    super.key,
    required this.link,
    required this.demo,
    required this.onReprovision,
    required this.onPairAgain,
    required this.onFactoryResetComplete,
    required this.onConfigureWifi,
    required this.onReconfigure,
    required this.onAutoReconnect,
    required this.onSwitchController,
    required this.onAddController,
    required this.onPairController,
    required this.onRemoveController,
    required this.homeAssistant,
    this.initialTab = 0,
    this.viewOnly = false,
  });

  final EsphomeLink link;
  final bool viewOnly;
  final HomeAssistantLink homeAssistant;
  final DemoCook demo;
  final VoidCallback onReprovision;
  final VoidCallback onPairAgain;
  final Future<void> Function() onFactoryResetComplete;
  final VoidCallback onConfigureWifi;
  final VoidCallback onReconfigure;
  final Future<void> Function() onAutoReconnect;
  final Future<void> Function(String deviceId) onSwitchController;
  final VoidCallback onAddController;
  final Future<void> Function(String deviceId) onPairController;
  final Future<bool> Function(String deviceId, {required bool portalUnlink})
      onRemoveController;
  final int initialTab;

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  late int _tab = widget.initialTab;
  bool _tempsList = false;
  final _settingsNavKey = GlobalKey<NavigatorState>();
  final _recipesNavKey = GlobalKey<NavigatorState>();
  bool _firmwareRoutePending = false;
  final AllTempsVpsSync _vpsSync = AllTempsVpsSync();

  @override
  void initState() {
    super.initState();
    widget.link.state.addListener(_onRecipeFollowLive);
    widget.link.updateNotice.addListener(_onUpdateNotice);
    if (widget.link.updateNotice.value.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onUpdateNotice());
    }
    widget.link.grillFirmwareUpdateUiSignal.addListener(_onGrillFirmwareUpdateUi);
    widget.demo.recipeAlertSeq.addListener(_onDemoRecipeAlert);
    unawaited(_loadTempsPresentation());
    if (!widget.viewOnly && widget.link.capabilities.embedded) {
      // HA panel: integration probes come through HA, not the portal.
      _vpsSync.fetcher = (refresh) => widget.link.fetchAllTemps(refresh: refresh);
      _vpsSync.start();
    }
    if (!widget.viewOnly && widget.link.capabilities.vpsTempsBackfill) {
      _vpsSync.start();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.demo.running) return;
        unawaited(widget.link.restoreConfiguredHost());
        widget.onAutoReconnect();
      });
    }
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

  void _openManageControllers() {
    _selectTab(3);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _settingsNavKey.currentState?.pushNamed(
        SettingsControllersScreen.route,
      );
    });
  }

  @override
  void dispose() {
    _vpsSync.stop();
    widget.link.state.removeListener(_onRecipeFollowLive);
    widget.link.updateNotice.removeListener(_onUpdateNotice);
    widget.link.grillFirmwareUpdateUiSignal.removeListener(_onGrillFirmwareUpdateUi);
    widget.demo.recipeAlertSeq.removeListener(_onDemoRecipeAlert);
    super.dispose();
  }

  final _recipeFollow = RecipeFollowController();
  bool _recipeFollowOpening = false;

  void _onRecipeFollowLive() => _applyRecipeFollow(tabEnter: false);

  /// The user opened Recipes, or a different recipe started while this tab
  /// is visible. Control stays where it is.
  void _applyRecipeFollow({required bool tabEnter}) {
    if (!mounted || widget.viewOnly) return;
    final s = widget.link.state.value;
    final id = s.recipeId.trim();
    final decision = _recipeFollow.evaluate(
      enabled: widget.link.capabilities.recipeAutoFollow,
      recipesVisible: _tab == 2,
      running: RecipeFollowController.isRunning(s.recipeStatus),
      runningId: id,
      editorDirty: RecipeEditorScreen.unsavedEdits,
      tabEnter: tabEnter,
      alreadyShowingThisId:
          RecipeOverviewScreen.topRecipeId == id &&
          id.isNotEmpty &&
          RecipeEditorScreen.openCount == 0,
    );
    switch (decision) {
      case RecipeFollowDecision.none:
        return;
      case RecipeFollowDecision.banner:
        _showRunningRecipeBanner(s);
        return;
      case RecipeFollowDecision.open:
        unawaited(_openRecipeOverview(s));
        return;
    }
  }

  void _showRunningRecipeBanner(DeviceState s) {
    final name = s.recipeWaitingName.trim().isNotEmpty
        ? s.recipeWaitingName.trim()
        : 'Recipe';
    final id = s.recipeId.trim();
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        key: const ValueKey('recipe-follow-banner'),
        content: Text(RecipeFollowController.bannerText(name)),
        action: SnackBarAction(
          label: 'View',
          onPressed: () {
            if (!mounted) return;
            final now = widget.link.state.value;
            if (!RecipeFollowController.isRunning(now.recipeStatus) ||
                now.recipeId.trim() != id) {
              return;
            }
            unawaited(_openRecipeOverview(now, fromBanner: true));
          },
        ),
        duration: const Duration(seconds: 8),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Open the running recipe's overview. Never sends recipe_load (no loadNow).
  Future<void> _openRecipeOverview(
    DeviceState s, {
    bool fromBanner = false,
  }) async {
    final id = s.recipeId.trim();
    if (id.isEmpty || _recipeFollowOpening) return;
    if (!fromBanner &&
        RecipeOverviewScreen.topRecipeId == id &&
        RecipeEditorScreen.openCount == 0) {
      _recipeFollow.noteOpened(id);
      return;
    }

    _recipeFollowOpening = true;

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
    } catch (_) {
      // Portal steps are optional; live step index still comes from the controller.
    }

    if (!mounted) {
      _recipeFollowOpening = false;
      return;
    }
    final now = widget.link.state.value;
    if (!RecipeFollowController.isRunning(now.recipeStatus) ||
        now.recipeId.trim() != id) {
      _recipeFollowOpening = false;
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recipeFollowOpening = false;
      if (!mounted) return;
      final nav = _recipesNavKey.currentState;
      if (nav == null) return;
      if (RecipeEditorScreen.unsavedEdits && !fromBanner) {
        _showRunningRecipeBanner(now);
        return;
      }
      if (RecipeOverviewScreen.topRecipeId == id &&
          RecipeEditorScreen.openCount == 0) {
        _recipeFollow.noteOpened(id);
        return;
      }
      if (nav.canPop()) {
        nav.popUntil((route) => route.isFirst);
      }
      _recipeFollow.noteOpened(id);
      final routeName = 'recipe:$id';
      unawaited(
        nav.push<void>(
          MaterialPageRoute(
            settings: RouteSettings(name: routeName),
            builder: (_) => RecipeOverviewScreen(
              recipe: recipe,
              link: widget.link,
              demo: widget.demo,
              // Same pills as the list path. They stay disabled while running.
              // loadNow stays false: do not send recipe_load.
              onModify: (current) => _editFollowedRecipe(current),
              onDelete: () => _deleteFollowedRecipe(recipe),
            ),
          ),
        ),
      );
    });
  }

  Future<Object?> _editFollowedRecipe(PortalRecipe recipe) async {
    if (widget.demo.running) {
      final nav = _recipesNavKey.currentState;
      final ctx = nav?.context;
      if (ctx != null && ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(content: Text('Demo recipes cannot be changed.')),
        );
      }
      return false;
    }
    final nav = _recipesNavKey.currentState;
    if (nav == null) return false;
    return nav.push<Object?>(
      MaterialPageRoute(builder: (_) => RecipeEditorScreen(recipe: recipe, link: widget.link)),
    );
  }

  Future<bool> _deleteFollowedRecipe(PortalRecipe recipe) async {
    if (widget.demo.running) {
      await _editFollowedRecipe(recipe);
      return false;
    }
    final nav = _recipesNavKey.currentState;
    if (nav == null) return false;
    final yes = await showDialog<bool>(
      context: nav.context,
      builder: (ctx) => AlertDialog(
        content: Text(
          'Delete ${recipe.name}? This removes it from the app and the portal.',
        ),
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
    if (yes != true) return false;
    final err = await PortalApi().deleteRecipe(recipe.id);
    if (!nav.mounted) return false;
    final gone = err == null || portalRecipeAlreadyGone(err);
    if (!gone) {
      await showDialog<void>(
        context: nav.context,
        builder: (ctx) => AlertDialog(
          title: const Text('Could not delete'),
          content: Text(err ?? 'Could not delete'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return false;
    }
    nav.pop();
    return true;
  }

  void _onGrillFirmwareUpdateUi() {
    if (!mounted || widget.viewOnly) return;
    _openSettingsAboutForGrillUpdate();
  }

  void _openSettingsAboutForGrillUpdate() {
    if (widget.link.firmwareScreenOpen.value || _firmwareRoutePending) return;
    _firmwareRoutePending = true;
    setState(() => _tab = 3);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _firmwareRoutePending = false;
      if (!mounted) return;
      if (widget.link.firmwareScreenOpen.value) return;
      final nav = _settingsNavKey.currentState;
      if (nav == null) return;
      openSettingsFirmware(nav);
    });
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

  void _onUpdateNotice() {
    final text = widget.link.updateNotice.value;
    if (text.isEmpty || !mounted) return;
    widget.link.updateNotice.value = '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _selectTab(int i) {
    if (i == 3 && _tab == 3) {
      final nav = _settingsNavKey.currentState;
      if (nav != null && nav.canPop()) {
        nav.pop();
        return;
      }
      setState(() => _tab = 0);
      return;
    }
    final enterRecipes = i == 2 && _tab != 2;
    setState(() => _tab = i);
    if (enterRecipes) _applyRecipeFollow(tabEnter: true);
  }

  Widget _embeddedChild({required int tabIndex, required Widget child}) {
    return EmbedLayout.wrap(
      embedded: widget.link.isEmbedded,
      tabIndex: tabIndex,
      child: child,
    );
  }

  Widget _phoneHome() {
    return HomeScreen(
      link: widget.link,
      demo: widget.demo,
      vpsSync: _vpsSync,
      onOpenConnect:
          widget.link.capabilities.wifiProvision ? _openConnect : null,
      onReconfigure: widget.onReconfigure,
      onSwitchController: widget.onSwitchController,
      onAddController: widget.onAddController,
      onPairController: widget.onPairController,
      onManageControllers: widget.link.capabilities.controllerPicker
          ? _openManageControllers
          : null,
    );
  }

  Widget _tempsTab() {
    return TempsTabScreen(
      link: widget.link,
      demo: widget.demo,
      vpsSync: _vpsSync,
      visible: _tab == 1,
      listView: _tempsList,
    );
  }

  Widget _recipesTab() {
    return RecipesTabNavigator(
      link: widget.link,
      demo: widget.demo,
      navigatorKey: _recipesNavKey,
      enablePortalRecipes: widget.link.capabilities.portalRecipes,
      haRecipesEntryId:
          widget.link.capabilities.haRecipes ? widget.link.haEntryId : null,
      onRecipeStarted: () => setState(() => _tab = 0),
    );
  }

  Widget _settingsTab() {
    return SettingsTab(
      link: widget.link,
      homeAssistant: widget.homeAssistant,
      demo: widget.demo,
      navigatorKey: _settingsNavKey,
      onReprovision: widget.onReprovision,
      onPairAgain: widget.onPairAgain,
      onAddController: widget.onAddController,
      onPairController: widget.onPairController,
      onFactoryResetComplete: widget.onFactoryResetComplete,
      onLanReconnect: widget.onAutoReconnect,
      onOpenConnect:
          widget.link.capabilities.wifiProvision ? _openConnect : () {},
      onClose: () => _selectTab(0),
      onRemoveController: widget.onRemoveController,
    );
  }

  Widget _tabletSection() {
    switch (_tab) {
      case 1:
        return _tempsTab();
      case 2:
        return _recipesTab();
      case 3:
        return _settingsTab();
      case 4:
        return TuningScreen(link: widget.link, embeddedInShell: true);
      default:
        return const SizedBox.shrink();
    }
  }

  /// Firmware screen hides the status bar. An update also hides Wi-Fi
  /// connecting and other link status on every tab.
  bool get _hideFirmwareLinkChrome {
    final onFirmware = widget.link.firmwareScreenOpen.value && _tab == 3;
    final s = widget.link.state.value;
    final terminal = firmwareNoteIsTerminal(s.fwUpdateNote);
    final step = firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote);
    final starting = widget.link.firmwareUpdateActive.value && !terminal && s.fwProgress < 0;
    return onFirmware || step || starting;
  }

  Future<void> _openConnect() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsLook(
          child: ManualIpScreen(
            link: widget.link,
            onBluetooth: widget.onConfigureWifi,
          ),
        ),
      ),
    );
  }

  void _openLinkLog() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SettingsLook(child: LinkLogScreen())),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PhoneAppTheme.instance,
      builder: (context, _) {
        return ValueListenableBuilder(
          valueListenable: widget.link.state,
          builder: (context, s, child) {
            return Semantics(
              container: true,
              label: s.connected
                  ? AutomationSemantics.smokerConnected
                  : AutomationSemantics.smokerDisconnected,
              child: child,
            );
          },
          child: Scaffold(
            backgroundColor: CookTheme.bgTop,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          bottom: false,
          minimum: EdgeInsets.only(
            top: Theme.of(context).platform == TargetPlatform.android
                ? MediaQuery.viewPaddingOf(context).top
                : 0,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tablet = widget.link.isEmbedded &&
                  !widget.viewOnly &&
                  HaTabletLayout.useTablet(
                    Size(constraints.maxWidth, constraints.maxHeight),
                  );
              if (tablet) {
                return HaTabletDashboard(
                  link: widget.link,
                  demo: widget.demo,
                  vpsSync: _vpsSync,
                  tabIndex: _tab,
                  onSelectTab: _selectTab,
                  onSwitchController: widget.onSwitchController,
                  haControllerList: widget.link.listGrills,
                  section: _tabletSection(),
                );
              }
              return Column(
            children: [
              if (!widget.viewOnly && widget.link.capabilities.firmwareBanners) ...[
                GrillFirmwareAlertBanner(link: widget.link),
                GrillFirmwareProgressBanner(link: widget.link),
              ],
              Expanded(
                child: widget.viewOnly
                    ? HomeScreen(
                        link: widget.link,
                        demo: widget.demo,
                        onOpenConnect: null,
                        onReconfigure: () {},
                      )
                    : IndexedStack(
                        index: _tab,
                        children: [
                          _embeddedChild(
                            tabIndex: 0,
                            child: _phoneHome(),
                          ),
                          _embeddedChild(
                            tabIndex: 1,
                            child: _tempsTab(),
                          ),
                          _embeddedChild(
                            tabIndex: 2,
                            child: _recipesTab(),
                          ),
                          _embeddedChild(
                            tabIndex: 3,
                            child: _settingsTab(),
                          ),
                          if (widget.link.capabilities.tuningTab)
                            _embeddedChild(
                              tabIndex: 4,
                              child: TuningScreen(
                                link: widget.link,
                                embeddedInShell: true,
                              ),
                            ),
                        ],
                      ),
              ),
              ListenableBuilder(
                listenable: Listenable.merge([
                  widget.link.state,
                  widget.link.firmwareScreenOpen,
                  widget.link.firmwareUpdateActive,
                ]),
                builder: (context, _) {
                  final hideLinkChrome = _hideFirmwareLinkChrome;
                  if (widget.viewOnly ||
                      !widget.link.capabilities.lanStatusChrome ||
                      _tab != 0 ||
                      widget.demo.running ||
                      hideLinkChrome) {
                    return const SizedBox.shrink();
                  }
                  return LanConnectionBanner(
                    link: widget.link,
                    onTap: _openLinkLog,
                  );
                },
              ),
              if (widget.viewOnly)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'View only — cook controls are disabled on the web portal.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: CookTheme.muted,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                child: ColoredBox(
                  color: CookTheme.card,
                  child: Material(
                    color: Colors.transparent,
                    elevation: 8,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            widget.link.state,
                            widget.link.firmwareScreenOpen,
                            widget.link.firmwareUpdateActive,
                          ]),
                          builder: (context, _) {
                            if (_tab == 1 || _hideFirmwareLinkChrome) {
                              return const SizedBox.shrink();
                            }
                            return ShellGrillStatusBar(
                              link: widget.link,
                              demo: widget.demo,
                              onTap: (widget.viewOnly ||
                                      !widget.link.capabilities.lanStatusChrome)
                                  ? null
                                  : _openLinkLog,
                            );
                          },
                        ),
                        if (!widget.viewOnly)
                          ShellBottomNav(
                            index: _tab,
                            onSelected: _selectTab,
                            tempsList: _tempsList,
                            onTempsPresentation: _chooseTempsPresentation,
                            showHaTuningTab: widget.link.capabilities.tuningTab,
                            showDemoBadge: widget.link.isEmbedded &&
                                widget.demo.running,
                          ),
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
      ),
        );
      },
    );
  }
}
