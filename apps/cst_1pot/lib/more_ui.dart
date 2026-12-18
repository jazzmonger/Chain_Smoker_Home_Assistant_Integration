import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'app_color_theme.dart';
import 'phone_app_theme.dart';

/// Settings tokens. Surfaces and type follow the phone color theme.
/// Green, the alarm pink, and the busy gold do not.
class MoreUi {
  static AppColorTheme get _c => PhoneAppTheme.instance.colors;
  static bool get _light => _c.light;

  /// Display + Flutter web: GX 7-inch 18. iPhone/Android: GX portrait 14.
  static const bool compactType = !kIsWeb;

  static Color get bg => _c.bg;
  static Color get card => _c.surface;
  static Color get tertiary =>
      Color.lerp(_c.text, _c.bg, _light ? 0.35 : 0.45)!;
  static Color get field =>
      Color.lerp(_c.surface, _c.text, _light ? 0.06 : 0.08)!;
  static Color get crumb =>
      Color.lerp(_c.surface, _c.text, _light ? 0.08 : 0.10)!;
  static Color get border =>
      Color.lerp(_c.surface, _c.text, _light ? 0.16 : 0.14)!;
  static Color get text => _c.text;
  static Color get muted => Color.lerp(_c.text, _c.bg, _light ? 0.38 : 0.42)!;

  /// Primary buttons and active controls.
  static Color get cyan => _c.primary;
  static Color get blue => _c.primary;

  /// Connected / on. Same in every theme.
  static const Color green = Color(0xFF30D158);

  /// Busy. Same in every theme.
  static const Color statusBusy = Color(0xFFEAB308);

  /// Alarm. Same in every theme.
  static const Color statusError = Color(0xFFF472B6);

  /// BLE badge. Same in every theme.
  static const Color ble = Color(0xFF3B82F6);
  static Color get press => _light ? const Color(0xFFE5E5EA) : const Color(0xFF2A2A2E);
  static Color get crumbNavy =>
      _light ? const Color(0xFFD6E4F5) : const Color(0xFF11253B);
  static const Color crumbBlue = Color(0xFF387DC5);

  static const double crumbHeight = 38;
  static const double crumbTopMargin = 9;
  static const double crumbBarHeight = 56;

  /// Path bar with back only (Settings hub). No duplicate Settings crumb.
  static const double crumbBarBackOnlyHeight = 44;
  static const double crumbLhs = 7;
  static const double crumbRhs = 10;
  static const double crumbHPad = 15;
  static const double crumbLeftPad = 16;
  static const double crumbBackGap = 15;
  static const double crumbBackSize = 32;
  static const double crumbChipGap = 5;

  static const double groupRadius = compactType ? 24 : 10;
  static const double rowMinHeight = compactType ? 44 : 54;
  static const double pagePad = 16;
  static const double groupGap = compactType ? 32 : 22;
  static const double headerBelow = 8;
  static const double footerAbove = 7;
  static const double dividerIndentNoIcon = 16;
  static const double dividerIndentIcon = 16;

  static const double appBarTitle = compactType ? 17 : 14;
  static const double pageTitle = compactType ? 17 : 16;
  static const double tileTitle = compactType ? 17 : 16;
  static const double tileSubtitle = 13;
  static const double body = compactType ? 17 : 16;
  static const double caption = 13;
  static const double section = 13;
  static const double value = compactType ? 17 : 16;
  static const double icon = compactType ? 16 : 18;
  static const double crumbFontSize = compactType ? 14 : 18;
  static const double hopperPct = compactType ? 16 : 20;

  static List<BoxShadow> get cardShadow => _light
      ? const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 12,
            offset: Offset(0, 2),
          ),
        ]
      : const [];

  static TextStyle get crumbStyle => TextStyle(
    fontFamily: 'Roboto',
    color: text,
    fontSize: crumbFontSize,
    fontWeight: FontWeight.w400,
    height: 1.0,
  );

  static TextStyle get appBarTitleStyle => TextStyle(
    color: text,
    fontSize: appBarTitle,
    fontWeight: FontWeight.w600,
  );

  static TextStyle get pageTitleStyle => TextStyle(
    color: text,
    fontSize: pageTitle,
    fontWeight: FontWeight.w600,
  );

  static TextStyle get tileTitleStyle => TextStyle(
    color: text,
    fontSize: tileTitle,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.4,
  );

  static TextStyle get tileSubtitleStyle => TextStyle(
    color: muted,
    fontSize: tileSubtitle,
    height: 1.3,
  );

  static TextStyle get bodyStyle => TextStyle(
    color: text,
    fontSize: body,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.4,
  );

  static TextStyle get captionStyle => TextStyle(
    color: muted,
    fontSize: caption,
    height: 1.35,
  );

  static TextStyle get sectionStyle => TextStyle(
    color: muted,
    fontSize: compactType ? 15 : section,
    fontWeight: compactType ? FontWeight.w600 : FontWeight.w400,
    letterSpacing: -0.2,
  );

  static TextStyle get valueStyle => TextStyle(
    color: muted,
    fontSize: value,
    fontWeight: FontWeight.w400,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  static const double fieldFont = compactType ? 17 : 14;

  static TextStyle get fieldTextStyle => TextStyle(
    color: text,
    fontSize: fieldFont,
    height: 1.25,
  );

  static InputDecoration outlinedField({String? label, String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(color: muted, fontSize: 13),
      floatingLabelStyle: TextStyle(color: muted, fontSize: 13),
      hintStyle: TextStyle(color: muted, fontSize: fieldFont),
      isDense: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.fromLTRB(12, 18, 12, 10),
      filled: true,
      fillColor: field,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: blue, width: 1),
      ),
    );
  }

  static InputDecoration fieldDecoration({String? hint}) {
    return InputDecoration(
      filled: true,
      fillColor: field,
      hintText: hint,
      hintStyle: TextStyle(color: muted, fontSize: fieldFont),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: blue, width: 1),
      ),
    );
  }
}
