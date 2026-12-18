import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:web/web.dart' as web;

import 'active_controller_scope.dart';
import 'controller_profile.dart';
import 'controller_registry.dart';
import 'cook_theme.dart';
import 'demo/demo_cook.dart';
import 'demo/demo_web_shell.dart';
import 'esphome_link.dart';
import 'phone_app_theme.dart';

/// Smoker name everywhere in the website demo.
const String kWebDemoSmokerName = 'Chain Smoker';

/// Local-only id for the demo smoker (browser storage, never sent anywhere).
const String _kWebDemoDeviceId = 'demo-chain-smoker';

/// Compile-time lock. The website demo is built with
/// `--dart-define=DEMO=true`; there is no runtime switch out of demo mode.
const bool kWebDemo = bool.fromEnvironment('DEMO');

/// Public website demo (`https://www.chainsmoker.net/demo/`).
///
/// Locked demo: simulated cook only. It never starts the portal live feed,
/// never signs in, and never opens LAN, BLE, MQTT, or portal connections.
/// `?screen=` picks the first screen (control, smoke, temps, temps-all,
/// temps-list, temps-graph, recipes, recipe-brisket). `temps-all` and
/// `temps-list` open the Temps tab in the All Temps list; `temps-graph`
/// forces the graph. Plain `temps` uses the stored Graphs/List preference.
/// Unknown values open Control.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DemoWebApp());
}

class DemoWebApp extends StatefulWidget {
  const DemoWebApp({super.key});

  @override
  State<DemoWebApp> createState() => _DemoWebAppState();
}

class _DemoWebAppState extends State<DemoWebApp> {
  // Web link with no feed: it stays idle because startPortalWebLive is never called.
  final _link = EsphomeLink();
  final _demo = DemoCook();
  var _ready = false;

  @override
  void initState() {
    super.initState();
    if (kWebDemo) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_boot()));
    }
  }

  Future<void> _boot() async {
    try {
      await PhoneAppTheme.instance.load();
    } catch (_) {}
    try {
      final registry = ControllerRegistry.instance;
      await registry.upsertProfile(
        const ControllerProfile(
          deviceId: _kWebDemoDeviceId,
          displayName: kWebDemoSmokerName,
        ),
      );
      await registry.setActive(_kWebDemoDeviceId);
    } catch (_) {}
    _link.state.value = _link.state.value.copyWith(
      smokerDisplayName: kWebDemoSmokerName,
    );
    _demo.displayNameOverride = kWebDemoSmokerName;
    _demo.start(setpointF: 225);
    if (!mounted) return;
    setState(() => _ready = true);
  }

  @override
  void dispose() {
    _demo.dispose();
    unawaited(_link.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = Uri.base.queryParameters['screen']?.trim().toLowerCase() ?? '';
    return MaterialApp(
      title: 'Chain Smoker app demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: CookTheme.bgTop,
      ),
      home: ActiveControllerScope(
        registry: ControllerRegistry.instance,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: !kWebDemo
              ? const Center(
                  child: Text(
                    'Build with --dart-define=DEMO=true',
                    style: TextStyle(color: Color(0xFFF4F4F5)),
                  ),
                )
              : _ready
                  ? Column(
                      children: [
                        // Full page (iPad/iPhone, or "Open full screen"): a way
                        // back to the site and a clear demo label.
                        if (!_framed) const _DemoTopBar(),
                        Expanded(
                          child: Center(
                            // Phone width on a tablet or desktop.
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 430),
                              child: DemoWebShell(
                                link: _link,
                                demo: _demo,
                                initialScreen: screen,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : const Center(
                      child: CircularProgressIndicator(color: Color(0xFF22D3EE)),
                    ),
        ),
      ),
    );
  }
}

/// True inside the /demo/ phone frame (same-origin iframe).
bool get _framed {
  try {
    return web.window.frameElement != null;
  } catch (_) {
    return true;
  }
}

class _DemoTopBar extends StatelessWidget {
  const _DemoTopBar();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            TextButton.icon(
              onPressed: () => unawaited(
                launchUrl(Uri.base.resolve('/'), webOnlyWindowName: '_self'),
              ),
              icon: const Icon(Icons.arrow_back, color: Color(0xFFF4F4F5), size: 20),
              label: const Text(
                'chainsmoker.net',
                style: TextStyle(color: Color(0xFFF4F4F5), fontSize: 15),
              ),
            ),
            const Spacer(),
            const Padding(
              padding: EdgeInsets.only(right: 14),
              child: Text(
                'DEMO MODE',
                style: TextStyle(
                  color: Color(0xFFFFBF47),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
