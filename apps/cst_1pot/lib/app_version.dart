import 'package:package_info_plus/package_info_plus.dart';

/// Version of the binary that is running.
///
/// Android reads versionName and versionCode. iOS reads
/// CFBundleShortVersionString and CFBundleVersion. Those are written from
/// pubspec.yaml when the app is built. About uses this, not a second copy.
abstract final class AppVersion {
  static String name = '';
  static String build = '';
  static var _loaded = false;

  /// UTC date of the release bump (update when the published version changes).
  static const String buildDate = '2026-12-03';

  /// Shown in About so Jeff can confirm the dev install replaced the old binary.
  static const String installMarker = 'Temps colors on the controller';

  /// `0.0.25-beta1+150`. Empty until [load] has read the package.
  static String get label {
    if (name.isEmpty && build.isEmpty) return '--';
    if (build.isEmpty) return name;
    if (name.isEmpty) return build;
    return '$name+$build';
  }

  /// Read the installed package. Safe to call more than once.
  static Future<void> load() async {
    if (_loaded) return;
    try {
      final info = await PackageInfo.fromPlatform();
      final version = info.version.trim();
      final number = info.buildNumber.trim();
      if (version.isEmpty && number.isEmpty) return;
      name = version;
      build = number;
      _loaded = true;
    } catch (_) {}
  }
}
