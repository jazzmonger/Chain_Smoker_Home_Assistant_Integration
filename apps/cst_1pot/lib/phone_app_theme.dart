import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_color_theme.dart';

/// Phone color theme. Does not change the controller panel.
class PhoneAppTheme extends ChangeNotifier {
  PhoneAppTheme._();

  static final PhoneAppTheme instance = PhoneAppTheme._();

  static const _key = 'cst1pot_phone_color_theme';
  static const _legacyDarkKey = 'cst1pot_phone_theme_dark';

  String _id = AppColorTheme.ember.id;

  AppColorTheme get colors => AppColorTheme.byId(_id);

  /// True for every theme except Daylight.
  bool get dark => !colors.light;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_key);
    if (saved != null && AppColorTheme.all.any((t) => t.id == saved)) {
      _id = saved;
    } else if (p.getBool(_legacyDarkKey) == false) {
      _id = AppColorTheme.daylight.id;
    } else {
      _id = AppColorTheme.ember.id;
    }
    _applySystemChrome();
    notifyListeners();
  }

  Future<void> setTheme(String id) async {
    final next = AppColorTheme.byId(id).id;
    if (next == _id && id == next) return;
    _id = next;
    _applySystemChrome();
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, _id);
  }

  /// Old dark/light switch. Dark returns to Ember Cyan. Light is Daylight.
  Future<void> setDark(bool dark) async {
    await setTheme(dark ? AppColorTheme.ember.id : AppColorTheme.daylight.id);
  }

  void _applySystemChrome() {
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      ),
    );
  }
}
