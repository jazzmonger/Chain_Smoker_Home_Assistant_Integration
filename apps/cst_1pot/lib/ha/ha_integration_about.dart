/// Payload of `chain_smoker/integration_about`.
class HaIntegrationAbout {
  const HaIntegrationAbout({
    required this.installed,
    required this.latest,
    required this.updateAvailable,
    required this.updatePath,
  });

  final String installed;
  final String latest;
  final bool updateAvailable;
  final String updatePath;

  static const empty = HaIntegrationAbout(
    installed: '',
    latest: '',
    updateAvailable: false,
    updatePath: '',
  );

  static HaIntegrationAbout fromJson(Map<String, dynamic> raw) {
    final installed = raw['installed']?.toString().trim() ?? '';
    final latest = raw['latest']?.toString().trim() ?? '';
    final path = raw['update_path']?.toString().trim() ?? '';
    final flag = raw['update_available'];
    final available = flag == true ||
        flag == 1 ||
        flag == 'true' ||
        (flag == null && haIntegrationUpdateAvailable(installed, latest));
    return HaIntegrationAbout(
      installed: installed,
      latest: latest,
      updateAvailable: available && path.isNotEmpty,
      updatePath: path,
    );
  }
}

/// Semver compare used by widget tests when forcing a newer catalog.
bool haIntegrationUpdateAvailable(String installed, String latest) {
  final a = _semver(latest);
  final b = _semver(installed);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

List<int>? _semver(String raw) {
  var s = raw.trim();
  if (s.toLowerCase().startsWith('v') &&
      s.length > 1 &&
      int.tryParse(s[1]) != null) {
    s = s.substring(1);
  }
  final parts = <int>[];
  for (final bit in s.split('.')) {
    final m = RegExp(r'^(\d+)').firstMatch(bit);
    if (m == null) break;
    parts.add(int.parse(m.group(1)!));
    if (parts.length == 3) break;
  }
  if (parts.isEmpty) return null;
  while (parts.length < 3) {
    parts.add(0);
  }
  return parts;
}