import 'package:flutter/material.dart';

import '../app_version.dart';
import '../esphome_link.dart';
import '../screens/settings/settings_detail_screens.dart';

/// Simulator preview: `flutter run -t lib/dev/about_preview.dart`
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppVersion.load();
  final link = EsphomeLink();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF080A0C),
      ),
      home: SettingsAboutScreen(link: link),
    ),
  );
}
