import 'package:shared_preferences/shared_preferences.dart';

/// HA embed panel demo toggle — per browser (SharedPreferences / localStorage).
abstract final class PanelDemoPrefs {
  static const _key = 'cst1pot_ha_panel_demo_mode';

  static Future<bool> loadEnabled() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool(_key) ?? false;
  }

  static Future<void> saveEnabled(bool on) async {
    final p = await SharedPreferences.getInstance();
    if (on) {
      await p.setBool(_key, true);
    } else {
      await p.remove(_key);
    }
  }
}