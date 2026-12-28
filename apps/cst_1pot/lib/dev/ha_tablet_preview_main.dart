import 'package:flutter/material.dart';

import '../all_temps_vps_sync.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../ha_dashboard/ha_tablet_dashboard.dart';
import '../ha_dashboard/ha_tablet_theme.dart';

/// Local visual preview of the HA tablet dashboard with the 18-hour demo cook.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final demo = DemoCook()..start();
  runApp(_PreviewApp(demo: demo));
}

class _PreviewApp extends StatefulWidget {
  const _PreviewApp({required this.demo});
  final DemoCook demo;

  @override
  State<_PreviewApp> createState() => _PreviewAppState();
}

class _PreviewAppState extends State<_PreviewApp> {
  final _link = EsphomeLink();
  final _vps = AllTempsVpsSync();
  var _tab = 0;

  @override
  void dispose() {
    widget.demo.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: HaTabletTheme.bg,
      ),
      home: Scaffold(
        backgroundColor: HaTabletTheme.bg,
        body: HaTabletDashboard(
          link: _link,
          demo: widget.demo,
          vpsSync: _vps,
          tabIndex: _tab,
          onSelectTab: (i) => setState(() => _tab = i),
          section: Center(
            child: Text(
              ['Control', 'Temps', 'Recipes', 'Settings'][_tab.clamp(0, 3)],
              style: const TextStyle(color: HaTabletTheme.fg, fontSize: 22),
            ),
          ),
        ),
      ),
    );
  }
}
