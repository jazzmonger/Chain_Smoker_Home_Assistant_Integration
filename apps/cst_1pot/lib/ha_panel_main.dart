import 'package:flutter/material.dart';

import 'app_version.dart';
import 'ha/ha_panel_app.dart';

/// Web entry: Home Assistant sidebar panel (transport picked in [EsphomeLink] export).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppVersion.load();
  runApp(const HaPanelApp());
}