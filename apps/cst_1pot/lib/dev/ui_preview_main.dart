import 'dart:async';

import 'package:flutter/material.dart';

import '../active_controller_scope.dart';
import '../app_version.dart';
import '../controller_registry.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../home_assistant_link.dart';
import '../ipad_screen_scale.dart';
import '../phone_text_scale.dart';
import '../screens/shell_screen.dart';

/// Debug target for home UI on the iOS Simulator (hot reload).
/// Run: ./scripts/flutter-ui-preview.sh
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppVersion.load();
  runApp(const _HomeUiPreviewApp());
}

class _HomeUiPreviewApp extends StatefulWidget {
  const _HomeUiPreviewApp();

  @override
  State<_HomeUiPreviewApp> createState() => _HomeUiPreviewAppState();
}

class _HomeUiPreviewAppState extends State<_HomeUiPreviewApp> {
  final _link = EsphomeLink();
  final _ha = HomeAssistantLink();
  final _demo = DemoCook();

  @override
  void initState() {
    super.initState();
    _demo.start(setpointF: 225);
    _demo.powerOff();
    unawaited(PhoneFontSize.instance.load());
  }

  @override
  void dispose() {
    _demo.dispose();
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PhoneFontSize.instance,
      builder: (context, _) {
        return ActiveControllerScope(
      registry: ControllerRegistry.instance,
      child: MaterialApp(
        title: 'CST Home UI Preview',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: const Color(0xFF080A0C),
        ),
        builder: (context, child) {
          return MediaQuery(
            data: PhoneTextScale.apply(MediaQuery.of(context)),
            child: IpadScreenScale(
              child: child ?? const SizedBox.shrink(),
            ),
          );
        },
        home: ShellScreen(
          link: _link,
          homeAssistant: _ha,
          demo: _demo,
          onReprovision: () {},
          onPairAgain: () {},
          onFactoryResetComplete: () async {},
          onConfigureWifi: () {},
          onReconfigure: () {},
          onAutoReconnect: () async {},
          onSwitchController: (_) async {},
          onAddController: () {},
          onPairController: (_) async {},
          onRemoveController: (_, {required portalUnlink}) async => true,
        ),
      ),
    );
      },
    );
  }
}
