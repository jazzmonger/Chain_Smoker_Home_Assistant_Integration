import 'package:shared_preferences/shared_preferences.dart';

/// Temps tab: Graphs is the chart. List is the reading rows.
class TempsPresentationStore {
  static const _key = 'cst_temps_presentation';

  static Future<bool> loadList() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key) == 'list';
  }

  static Future<void> saveList(bool list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, list ? 'list' : 'graphs');
  }
}
