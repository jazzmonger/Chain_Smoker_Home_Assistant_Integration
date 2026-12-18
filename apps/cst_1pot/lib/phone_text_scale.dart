import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Type size for the phone app.
///
/// Android keeps the width scale below. The moto g 5G 2022 (about 411 logical
/// px) grows to roughly 1.86 so its letters match the share of the screen the
/// iPhone used to have. That Android number is the Standard size. Do not
/// change it.
///
/// iPhone Standard is [iosStandard] (1.5). Forcing scale 1 made the Control
/// screen letters about two-thirds of that previous size.
///
/// [PhoneFontSize] multiplies whichever platform Standard is in use. The
/// system font-size control is not added on top.
abstract final class PhoneTextScale {
  static const iphoneShortest = 390.0;
  static const maxFactor = 2.0;

  /// Restored iPhone size. Android does not use this.
  static const iosStandard = 1.5;

  /// Extra logical px of short side over which type goes from 1 to [maxFactor].
  /// The moto g 5G 2022 sits about 21 px past the iPhone. That step has to
  /// reach the iPhone's letter size, which a plain width ratio does not.
  static const _growOver = 25.0;

  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  /// Width scale for a phone wider than the iPhone. 1 on the iPhone.
  static double factor(Size size) {
    final side = size.shortestSide;
    if (side <= iphoneShortest) return 1;
    final t = math.min(1.0, (side - iphoneShortest) / _growOver);
    return 1 + t * (maxFactor - 1);
  }

  /// Cook screens. iPhone uses [iosStandard]. Android uses [factor].
  static double homeBase(Size size, {bool? ios}) =>
      (ios ?? _ios) ? iosStandard : factor(size);

  /// Settings rows. Android stays at the layout size so Standard does not wrap.
  /// iPhone uses the same restored size as the cook screen.
  static double settingsBase({bool? ios}) => (ios ?? _ios) ? iosStandard : 1;

  static MediaQueryData apply(MediaQueryData mq) {
    final scale = homeBase(mq.size) * PhoneFontSize.instance.step;
    return mq.copyWith(textScaler: TextScaler.linear(scale));
  }
}

/// Settings, Display, Font size. Standard (step 1) is each platform's default.
class PhoneFontSize extends ChangeNotifier {
  PhoneFontSize._();

  static final PhoneFontSize instance = PhoneFontSize._();

  static const _key = 'cst1pot_phone_font_step';

  /// Relative to Standard. Index 2 is the default on both phones.
  static const steps = <double>[0.70, 0.85, 1.0, 1.15, 1.30];
  static const standardIndex = 2;

  int _index = standardIndex;

  int get index => _index;

  double get step => steps[_index];

  String get label {
    switch (_index) {
      case 0:
        return 'Small';
      case 1:
        return 'Medium';
      case 3:
        return 'Large';
      case 4:
        return 'Extra large';
      default:
        return 'Standard';
    }
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getInt(_key);
    if (saved != null && saved >= 0 && saved < steps.length) {
      _index = saved;
      notifyListeners();
    }
  }

  Future<void> setIndex(int index) async {
    final next = index.clamp(0, steps.length - 1);
    if (next == _index) return;
    _index = next;
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setInt(_key, _index);
  }
}
