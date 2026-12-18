import 'package:flutter/material.dart';

import '../more_ui.dart';
import '../phone_app_theme.dart';
import '../phone_text_scale.dart';
import 'cst_settings_list.dart' show CstBackCircle;

/// iOS Settings look (Apple HIG) for every settings / setup screen:
/// grouped black background, 17 pt body, 44 pt nav bar, and system blue.
/// Android Standard stays at the layout size so rows do not wrap. iPhone
/// Standard uses the restored cook-screen size. The font-size step applies
/// on top. The cook home screen does not use this.
class SettingsLook extends StatelessWidget {
  const SettingsLook({super.key, required this.child});

  final Widget child;

  static ThemeData theme(ThemeData base) {
    final blue = MoreUi.blue;
    final shape12 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    const label17 = TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -0.4);
    final switchTrackOff =
        PhoneAppTheme.instance.dark ? const Color(0xFF39393D) : const Color(0xFFE9E9EB);
    final tt = base.textTheme;
    return base.copyWith(
      scaffoldBackgroundColor: MoreUi.bg,
      canvasColor: MoreUi.bg,
      dividerColor: MoreUi.border,
      colorScheme: base.colorScheme.copyWith(primary: blue, secondary: blue),
      textTheme: tt.copyWith(
        bodyLarge: tt.bodyLarge?.copyWith(fontSize: 17, letterSpacing: -0.4),
        bodyMedium: tt.bodyMedium?.copyWith(fontSize: 15, letterSpacing: -0.2),
        bodySmall: tt.bodySmall?.copyWith(fontSize: 13, color: MoreUi.muted),
        titleMedium: tt.titleMedium?.copyWith(fontSize: 17, letterSpacing: -0.4),
        titleLarge: tt.titleLarge?.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
        labelLarge: tt.labelLarge?.copyWith(fontSize: 17),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: MoreUi.bg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: blue,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        toolbarHeight: 44,
        iconTheme: IconThemeData(color: blue, size: 22),
        actionsIconTheme: IconThemeData(color: blue, size: 22),
        titleTextStyle: TextStyle(
          color: MoreUi.text,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: blue,
          foregroundColor: Colors.white,
          disabledBackgroundColor: MoreUi.field,
          minimumSize: const Size(0, 50),
          shape: shape12,
          textStyle: label17,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: blue,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 50),
          shape: shape12,
          elevation: 0,
          textStyle: label17,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: blue,
          backgroundColor: MoreUi.card,
          side: BorderSide.none,
          minimumSize: const Size(0, 50),
          shape: shape12,
          textStyle: label17.copyWith(fontWeight: FontWeight.w400),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: blue,
          textStyle: const TextStyle(fontSize: 17, letterSpacing: -0.4),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: MoreUi.card,
        isDense: true,
        hintStyle: TextStyle(color: MoreUi.muted, fontSize: 17),
        labelStyle: TextStyle(color: MoreUi.muted, fontSize: 13),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: blue, width: 1),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? MoreUi.green : switchTrackOff,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: TextStyle(color: MoreUi.text, fontSize: 17, letterSpacing: -0.4),
        subtitleTextStyle: TextStyle(color: MoreUi.muted, fontSize: 13),
        minVerticalPadding: 10,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: MoreUi.card,
        contentTextStyle: TextStyle(color: MoreUi.text, fontSize: 15),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: MoreUi.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        titleTextStyle: TextStyle(color: MoreUi.text, fontSize: 17, fontWeight: FontWeight.w600),
        contentTextStyle: TextStyle(color: MoreUi.text, fontSize: 13, height: 1.35),
      ),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => CstBackCircle.glyph(),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: MoreUi.muted),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        PhoneAppTheme.instance,
        PhoneFontSize.instance,
      ]),
      builder: (context, _) {
        final mq = MediaQuery.of(context);
        final scale = PhoneTextScale.settingsBase() * PhoneFontSize.instance.step;
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(scale)),
          child: Theme(data: theme(Theme.of(context)), child: child),
        );
      },
    );
  }
}
