/// Merge portal All Temps with the integration coordinator history buffer.
///
/// Portal points stay when present. Coordinator points fill gaps the portal
/// did not send, including a panel reload while the portal is signed out.
Map<String, dynamic>? mergeHaTempHistory({
  Map<String, dynamic>? portal,
  Map<String, dynamic>? history,
}) {
  if (portal == null && history == null) return null;
  final out = <String, dynamic>{
    ...?history,
    ...?portal,
  };
  final deviceId = (portal?['device_id'] ?? history?['device_id'] ?? '')
      .toString()
      .trim();
  if (deviceId.isNotEmpty) out['device_id'] = deviceId;

  for (final key in ['chamber_points', 'setpoint_points', 'firepot_points']) {
    out[key] = _mergePointLists(portal?[key], history?[key]);
  }

  final local = <String, dynamic>{};
  final historyLocal = history?['local_probe_points'];
  if (historyLocal is Map) {
    for (final entry in historyLocal.entries) {
      local[entry.key.toString()] = entry.value;
    }
  }
  final portalLocal = portal?['local_probe_points'];
  if (portalLocal is Map) {
    for (final entry in portalLocal.entries) {
      final key = entry.key.toString();
      local[key] = _mergePointLists(entry.value, local[key]);
    }
  }
  if (local.isNotEmpty) out['local_probe_points'] = local;
  return out;
}

List<dynamic> _mergePointLists(Object? primary, Object? extra) {
  final out = <dynamic>[];
  final seen = <String>{};
  void addAll(Object? raw) {
    if (raw is! List) return;
    for (final pt in raw) {
      if (pt is! List || pt.length < 2) continue;
      final ms = pt[0];
      final temp = pt[1];
      if (ms is! num || temp is! num) continue;
      final stamp = '${ms.round()}:${temp.toStringAsFixed(2)}';
      if (!seen.add(stamp)) continue;
      out.add(<num>[ms, temp]);
    }
  }

  addAll(primary);
  addAll(extra);
  out.sort((a, b) {
    final am = a is List && a.isNotEmpty && a[0] is num ? (a[0] as num) : 0;
    final bm = b is List && b.isNotEmpty && b[0] is num ? (b[0] as num) : 0;
    return am.compareTo(bm);
  });
  return out;
}
