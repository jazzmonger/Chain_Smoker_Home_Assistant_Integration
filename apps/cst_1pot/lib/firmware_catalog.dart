// Compare installed app and grill versions to what the 1-Pot portal published.

class GrillFirmwareAlert {
  const GrillFirmwareAlert({required this.version});

  final String version;
}

class UpdateCheck {
  const UpdateCheck({
    this.appVersion = '',
    this.appBuild = '',
    this.appUrl = '',
    this.appSha256 = '',
    this.appSize = 0,
    this.appUpdate = false,
    this.grillVersion = '',
    this.commsVersion = '',
    this.grillHw = '',
    this.grillUpdate = false,
    this.commsUpdate = false,
    this.grillAlertUser = false,
    this.checked = false,
  });

  final String appVersion;
  final String appBuild;
  final String appUrl;
  final String appSha256;
  final int appSize;
  final bool appUpdate;
  final String grillVersion;
  final String commsVersion;
  final String grillHw;
  final bool grillUpdate;
  final bool commsUpdate;
  final bool grillAlertUser;
  final bool checked;

  static const empty = UpdateCheck();

  String get notice {
    final parts = <String>[];
    if (appUpdate && appVersion.isNotEmpty) {
      parts.add('Phone app $appVersion is available.');
    }
    if (grillUpdate && grillVersion.isNotEmpty && !grillAlertUser) {
      final hw = grillHw.isEmpty ? '' : ' for hardware $grillHw';
      parts.add(
        'Core firmware ${firmwareVersionLabel(grillVersion, suffix: coreFwSuffix)} is available$hw.',
      );
    }
    if (commsUpdate && commsVersion.isNotEmpty) {
      parts.add(
        'Communications firmware ${firmwareVersionLabel(commsVersion, suffix: commsFwSuffix)} is available.',
      );
    }
    return parts.join(' ');
  }
}

/// Communications images use `-c5`. Core images use `-s3`.
const commsFwSuffix = '-c5';
const coreFwSuffix = '-s3';

final _firmwareCatalogDeviceId = RegExp(r'^cst1pot-[0-9a-f]{6}$');

/// Portal catalog id for an assigned Development controller.
///
/// `latest.json` switches channel only for `cst1pot-` plus six hex digits.
/// A `.local` suffix is stripped. Any other id is left off so the public
/// Stable catalog stays the default.
String? firmwareCatalogDeviceId(String? raw) {
  var s = (raw ?? '').trim().toLowerCase();
  if (s.endsWith('.local')) s = s.substring(0, s.length - 6);
  if (_firmwareCatalogDeviceId.hasMatch(s)) return s;
  return null;
}

/// Show a catalog or installed firmware version with its chip suffix.
String firmwareVersionLabel(String raw, {required String suffix}) {
  final v = raw.trim();
  if (v.isEmpty || v == '--') return v;
  final lower = v.toLowerCase();
  if (lower.endsWith('-c5') || lower.endsWith('-c6') || lower.endsWith('-s3')) {
    return v;
  }
  return '$v$suffix';
}

String _semverBody(String raw) {
  var s = raw.trim();
  final cut = RegExp(r'-(c5|c6|s3)$', caseSensitive: false).firstMatch(s);
  if (cut != null) s = s.substring(0, cut.start);
  return s;
}

/// Numeric major.minor.patch. A missing part is 0. Returns negative when [a] is older.
int _versionPart(String raw) {
  final m = RegExp(r'^(\d+)').firstMatch(raw.trim());
  if (m == null) return 0;
  return int.tryParse(m.group(1)!) ?? 0;
}

int compareSemver(String a, String b) {
  List<int> parts(String raw) {
    final bits = _semverBody(raw).split('.');
    return List<int>.generate(3, (i) {
      if (i >= bits.length) return 0;
      return _versionPart(bits[i]);
    });
  }

  final pa = parts(a);
  final pb = parts(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}

bool appIsBehind({
  required String installedName,
  required String installedBuild,
  required String? publishedName,
  required String? publishedBuild,
}) {
  final name = (publishedName ?? '').trim();
  if (name.isEmpty) return false;
  final cmp = compareSemver(installedName, name);
  if (cmp < 0) return true;
  if (cmp > 0) return false;
  final pubBuild = int.tryParse((publishedBuild ?? '').trim());
  final curBuild = int.tryParse(installedBuild.trim());
  if (pubBuild == null || curBuild == null) return false;
  return curBuild < pubBuild;
}

/// Installed app is newer than the published catalog. Not the same version.
bool appIsAhead({
  required String installedName,
  required String installedBuild,
  required String? publishedName,
  required String? publishedBuild,
}) {
  final name = (publishedName ?? '').trim();
  if (name.isEmpty) return false;
  final cmp = compareSemver(installedName, name);
  if (cmp > 0) return true;
  if (cmp < 0) return false;
  final pubBuild = int.tryParse((publishedBuild ?? '').trim());
  final curBuild = int.tryParse(installedBuild.trim());
  if (pubBuild == null || curBuild == null) return false;
  return curBuild > pubBuild;
}

bool grillIsBehind({
  required String installed,
  required String? published,
}) {
  final next = (published ?? '').trim();
  if (next.isEmpty || installed.trim().isEmpty) return false;
  return compareSemver(installed, next) < 0;
}

UpdateCheck updateCheckFrom({
  required String installedApp,
  required String installedBuild,
  required String installedGrill,
  String installedComms = '',
  required String hwRevision,
  Map<String, dynamic>? appLatest,
  Map<String, dynamic>? grillLatest,
  String platform = 'ios',
}) {
  String appVersion = '';
  String appBuild = '';
  String appUrl = '';
  String appSha256 = '';
  var appSize = 0;
  final block = platform == 'android'
      ? (appLatest?['android'])
      : (appLatest?['ios']);
  if (block is Map) {
    appVersion = block['version']?.toString().trim() ?? '';
    appBuild = block['build']?.toString().trim() ?? '';
    appUrl = block['url']?.toString().trim() ?? '';
    appSha256 = block['sha256']?.toString().trim().toLowerCase() ?? '';
    final sizeRaw = block['size'];
    if (sizeRaw is int) {
      appSize = sizeRaw;
    } else if (sizeRaw is num) {
      appSize = sizeRaw.toInt();
    } else if (sizeRaw != null) {
      appSize = int.tryParse(sizeRaw.toString().trim()) ?? 0;
    }
  }
  String grillVersion = '';
  final core = grillLatest?['core'];
  if (core is Map) {
    grillVersion = core['version']?.toString().trim() ?? '';
  }
  if (grillVersion.isEmpty) {
    grillVersion = grillLatest?['version']?.toString().trim() ?? '';
  }
  String commsVersion = '';
  final comms = grillLatest?['comms'];
  if (comms is Map) {
    commsVersion = comms['version']?.toString().trim() ?? '';
  }
  final grillAlert = grillLatest?['alert_user'] == true ||
      (core is Map && core['alert_user'] == true);
  final hw = hwRevision.trim().isNotEmpty
      ? hwRevision.trim()
      : (grillLatest?['hw_version']?.toString().trim() ?? '');
  return UpdateCheck(
    appVersion: appVersion,
    appBuild: appBuild,
    appUrl: appUrl,
    appSha256: appSha256,
    appSize: appSize,
    appUpdate: appIsBehind(
      installedName: installedApp,
      installedBuild: installedBuild,
      publishedName: appVersion,
      publishedBuild: appBuild,
    ),
    grillVersion: grillVersion,
    commsVersion: commsVersion,
    grillHw: hw,
    grillUpdate: grillIsBehind(installed: installedGrill, published: grillVersion),
    commsUpdate: grillIsBehind(installed: installedComms, published: commsVersion),
    grillAlertUser: grillAlert,
    checked: true,
  );
}

/// A finished update sentence. Progress may still be 100.
bool firmwareNoteIsTerminal(String note) {
  final t = note.trim().toLowerCase();
  if (t.isEmpty) return false;
  return t.contains('successful') ||
      t.contains('failed') ||
      t.contains('is current') ||
      t.contains('firmware is current');
}

/// Download or verify is still running. A finished note is not a running step.
bool firmwareStepActive({required int fwProgress, required String fwUpdateNote}) {
  if (firmwareNoteIsTerminal(fwUpdateNote)) return false;
  return fwProgress >= 0 && fwProgress <= 100;
}

/// Progress 100 without a finished note is the radio verify hold.
/// The cook board can already report the new version during that hold.
bool firmwareProgressIsVerifyHold(int fwProgress, String fwUpdateNote) {
  return fwProgress == 100 && !firmwareNoteIsTerminal(fwUpdateNote);
}

/// Banner line for an open update session.
///
/// A success sentence is withheld while a card still says Installing, and
/// until the installed version matches. The radio can publish "Core update
/// successful" before the phone has seen the new version.
String firmwareSessionStatusLine({
  required String note,
  required bool installingCore,
  required bool installingComms,
  required bool successConfirmed,
}) {
  final trimmed = note.trim();
  if (trimmed.isEmpty) return '';
  final lower = trimmed.toLowerCase();
  final success = lower.contains('successful') || lower.contains('update complete');
  if (success && (installingCore || installingComms || !successConfirmed)) {
    if (installingCore) return 'Installing Core';
    if (installingComms) return 'Installing Communications';
    return 'Installing';
  }
  return trimmed;
}
