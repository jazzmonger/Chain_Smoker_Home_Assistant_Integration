import 'dart:async';

import 'package:flutter/material.dart';

import '../../demo/demo_cook.dart';
import '../../phone_app_theme.dart';
import '../../controller_registry.dart';
import '../../notification_choices.dart';
import '../../esphome_link.dart';
import '../../home_assistant_link.dart';
import '../../more_ui.dart';
import '../../widgets/cst_settings_list.dart';
import '../../widgets/settings_look.dart';
import 'settings_controller_scope.dart';
import 'settings_controllers_screen.dart';
import 'settings_detail_screens.dart';
import 'settings_group_screen.dart';
import 'settings_notifications_screen.dart';
import '../../pellet_level_hw.dart';

/// Settings tab — nested navigator with GX path bar (panel hub parity).
class SettingsTab extends StatelessWidget {
  const SettingsTab({
    super.key,
    this.navigatorKey,
    required this.link,
    required this.homeAssistant,
    required this.demo,
    required this.onOpenConnect,
    required this.onReprovision,
    required this.onPairAgain,
    required this.onAddController,
    required this.onPairController,
    required this.onFactoryResetComplete,
    required this.onRemoveController,
    this.onLanReconnect,
    this.onClose,
  });

  final GlobalKey<NavigatorState>? navigatorKey;
  final EsphomeLink link;
  final HomeAssistantLink homeAssistant;
  final DemoCook demo;
  final VoidCallback onOpenConnect;
  final VoidCallback onReprovision;
  final VoidCallback onPairAgain;
  final VoidCallback onAddController;
  final Future<void> Function(String deviceId) onPairController;
  final Future<void> Function() onFactoryResetComplete;
  final Future<bool> Function(String deviceId, {required bool portalUnlink})
      onRemoveController;
  final Future<void> Function()? onLanReconnect;
  final VoidCallback? onClose;

  /// Hub rows: group drill-down or direct detail screen.
  static const _hubRoutes = [
    SettingsControllersScreen.route,
    SettingsGroupRoutes.connection,
    SettingsGroupRoutes.display,
    SettingsGroupRoutes.cook,
    SettingsNotificationsScreen.route,
    SettingsGroupRoutes.meatProbes,
    SettingsGroupRoutes.utilities,
    SettingsAboutScreen.route,
    SettingsGroupRoutes.demo,
    SettingsGroupRoutes.beta,
  ];

  static const _haPanelHubRoutes = [
    SettingsGroupRoutes.utilities,
    SettingsGroupRoutes.display,
    SettingsGroupRoutes.cook,
    SettingsNotificationsScreen.route,
    SettingsPelletCalScreen.route,
    SettingsGroupRoutes.demo,
    SettingsAboutScreen.route,
  ];

  List<String> _hubRoutesFor(EsphomeLink link) {
    final routes = List<String>.from(
      link.capabilities.compactSettingsHub ? _haPanelHubRoutes : _hubRoutes,
    );
    if (!pelletLevelHardwareAvailableFor(link.state.value)) {
      routes.remove(SettingsPelletCalScreen.route);
    }
    return routes;
  }

  static String _hubTitle(String route) {
    if (route == SettingsControllersScreen.route) return 'My controllers';
    if (route == SettingsPelletCalScreen.route) return 'Pellet level';
    if (route == SettingsAboutScreen.route) return 'About';
    if (route == SettingsNotificationsScreen.route) return 'Notifications';
    return SettingsGroupRoutes.titleFor(route);
  }

  Widget _groupPage(String route) => SettingsGroupScreen(
    routeName: route,
    link: link,
    demo: demo,
    onReprovision: onReprovision,
    onClose: onClose,
  );

  @override
  Widget build(BuildContext context) {
    return SettingsLook(
      child: SettingsControllerScope(
        link: link,
        child: Navigator(
        key: navigatorKey,
        onGenerateRoute: (settings) {
          final Widget page;
          switch (settings.name) {
            case SettingsWifiScreen.route:
              page = SettingsWifiScreen(
                link: link,
                onOpenConnect: onOpenConnect,
              );
            case SettingsControllerIdentityScreen.route:
              page = SettingsControllerIdentityScreen(link: link);
            case SettingsUnitsScreen.route:
              page = SettingsUnitsScreen(link: link);
            case SettingsThemeScreen.route:
              page = const SettingsThemeScreen();
            case SettingsFontSizeScreen.route:
              page = const SettingsFontSizeScreen();
            case SettingsBrightnessScreen.route:
              page = SettingsBrightnessScreen(link: link);
            case SettingsBacklightSleepScreen.route:
              page = SettingsBacklightSleepScreen(link: link);
            case SettingsTimeZoneScreen.route:
              page = SettingsTimeZoneScreen(link: link);
            case SettingsChildproofScreen.route:
              page = SettingsChildproofScreen(link: link);
            case SettingsRelightScreen.route:
              page = SettingsRelightScreen(link: link);
            case SettingsChamberCalScreen.route:
              page = SettingsChamberCalScreen(link: link);
            case SettingsPelletCalScreen.route:
              page = SettingsPelletCalScreen(link: link);
            case SettingsAboutScreen.route:
              page = SettingsAboutScreen(link: link);
            case SettingsNotificationsScreen.route:
              page = SettingsNotificationsScreen(link: link);
            case SettingsFirmwareScreen.route:
              page = SettingsFirmwareScreen(link: link);
            case SettingsFactoryResetScreen.route:
              page = SettingsFactoryResetScreen(
                link: link,
                onEnterMandatoryBleProvision: onFactoryResetComplete,
              );
            case SettingsControllersScreen.route:
              page = SettingsControllersScreen(
                onPairAgain: onPairAgain,
                onAddController: onAddController,
                onPairController: onPairController,
                onRemoveController: onRemoveController,
              );
            case SettingsHomeAssistantScreen.route:
              page = SettingsHomeAssistantScreen(
                link: link,
                homeAssistant: homeAssistant,
              );
            case SettingsMqttStatsScreen.route:
              page = SettingsMqttStatsScreen(link: link);
            case SettingsConnectionDetailsScreen.route:
              page = SettingsConnectionDetailsScreen(link: link);
            case SettingsGroupRoutes.utilities:
            case SettingsGroupRoutes.demo:
            case SettingsGroupRoutes.connection:
            case SettingsGroupRoutes.beta:
            case SettingsGroupRoutes.display:
            case SettingsGroupRoutes.cook:
            case SettingsGroupRoutes.meatProbes:
              page = _groupPage(settings.name!);
            default:
              page = SettingsHubScreen(
                link: link,
                demo: demo,
                onClose: onClose,
                hubRoutes: _hubRoutesFor(link),
              );
          }
          return MaterialPageRoute<void>(
            builder: (_) => page,
            settings: settings,
          );
        },
      ),
      ),
    );
  }
}

class SettingsHubScreen extends StatelessWidget {
  const SettingsHubScreen({
    super.key,
    required this.link,
    required this.demo,
    this.onClose,
    this.hubRoutes = SettingsTab._hubRoutes,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final VoidCallback? onClose;
  final List<String> hubRoutes;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        link.state,
        demo,
        PhoneAppTheme.instance,
        ControllerRegistry.instance,
        NotificationChoices.instance,
      ]),
      builder: (context, _) {
        final s = link.state.value;
        final shown = SettingsControllerScope.dataOf(context)?.name ?? '';
        return GxSettingsScaffold(
          path: const ['Settings'],
          onRootBack: onClose,
          // Scrollable: eight-plus rows do not fit a short iPad viewport, and
          // About (last row) must stay reachable.
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                children: [
                  CstSettingsRow(
                    title: 'Controller name',
                    value: shown.trim().isEmpty ? 'Not set' : shown,
                    onTap: () => unawaited(
                      editControllerDisplayName(context, link, shown),
                    ),
                  ),
                  for (var i = 0; i < hubRoutes.length; i++)
                    CstSettingsRow(
                      showTopDivider: true,
                      title: SettingsTab._hubTitle(hubRoutes[i]),
                      value: settingsHubRowSummary(
                        hubRoutes[i],
                        s,
                        link,
                        demoRunning: demo.running,
                        phoneThemeDark: PhoneAppTheme.instance.dark,
                      ),
                      showChevron: true,
                      onTap: () => Navigator.of(context).pushNamed(
                        hubRoutes[i],
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
