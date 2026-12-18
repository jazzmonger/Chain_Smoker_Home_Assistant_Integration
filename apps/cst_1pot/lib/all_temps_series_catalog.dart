import 'package:flutter/material.dart';

import 'all_temps_palette.dart';
import 'all_temps_probe_identity.dart';
import 'all_temps_probe_labels.dart';
import 'models/device_state.dart';
import 'models/live_probes.dart';

/// One plottable series on the All Temps tab, in display order.
enum AllTempsSeriesKind {
  chamber,
  firepot,
  localProbe,
  cloudProbe,
  setpoint,
}

class AllTempsSeriesCatalogEntry {
  const AllTempsSeriesCatalogEntry({
    required this.id,
    required this.label,
    required this.kind,
    this.live,
    this.color,
  });

  final String id;
  final String label;
  final AllTempsSeriesKind kind;
  final LiveProbeReading? live;
  final Color? color;
}

bool _preferLabel(String candidate, String existing, String rawId) {
  if (AllTempsProbeLabels.looksLikeMac(existing) &&
      !AllTempsProbeLabels.looksLikeMac(candidate)) {
    return true;
  }
  if (candidate.toLowerCase() == rawId.toLowerCase() &&
      existing.toLowerCase() != rawId.toLowerCase()) {
    return false;
  }
  if (existing.toLowerCase() == rawId.toLowerCase() &&
      candidate.toLowerCase() != rawId.toLowerCase()) {
    return true;
  }
  return candidate.length > existing.length;
}

AllTempsSeriesCatalogEntry _cloudEntry(LiveProbeReading p) {
  final canon = AllTempsProbeIdentity.canonicalProbeId(p.id);
  return AllTempsSeriesCatalogEntry(
    id: AllTempsProbeIdentity.cloudHistoryKey(p.id),
    label: AllTempsProbeLabels.displayLabel(id: p.id, label: p.label),
    kind: AllTempsSeriesKind.cloudProbe,
    live: LiveProbeReading(
      id: canon,
      label: AllTempsProbeLabels.displayLabel(id: p.id, label: p.label),
      tempF: p.tempF,
      colorHex: p.colorHex,
      sensors: p.sensors,
      provider: p.provider,
      lastUpdated: p.lastUpdated,
      transmitIntervalS: p.transmitIntervalS,
    ),
    color: p.color,
  );
}

void _putCloud(
  Map<String, AllTempsSeriesCatalogEntry> byCanon,
  LiveProbeReading p,
) {
  final canon = AllTempsProbeIdentity.canonicalProbeId(p.id);
  final next = _cloudEntry(p);
  final prev = byCanon[canon];
  if (prev == null) {
    byCanon[canon] = next;
    return;
  }
  byCanon[canon] = AllTempsSeriesCatalogEntry(
    id: next.id,
    label: _preferLabel(next.label, prev.label, p.id) ? next.label : prev.label,
    kind: next.kind,
    live: next.live,
    color: next.color ?? prev.color,
  );
}

/// Chamber first, local probes, then integration cloud probes (deduped).
List<AllTempsSeriesCatalogEntry> buildAllTempsSeriesCatalog(
  DeviceState s, {
  List<LiveProbeReading> vpsCloudProbes = const [],
  bool includeFirepot = true,
}) {
  final out = <AllTempsSeriesCatalogEntry>[
    const AllTempsSeriesCatalogEntry(
      id: 'chamber',
      label: 'Chamber',
      kind: AllTempsSeriesKind.chamber,
    ),
  ];
  if (includeFirepot) {
    out.add(
      const AllTempsSeriesCatalogEntry(
        id: 'firepot',
        label: 'FirePot',
        kind: AllTempsSeriesKind.firepot,
      ),
    );
  }

  for (final p in s.probesLocal.probes) {
    out.add(
      AllTempsSeriesCatalogEntry(
        id: AllTempsProbeIdentity.localHistoryKey(p.id),
        label: AllTempsProbeLabels.displayLabel(id: p.id, label: p.label),
        kind: AllTempsSeriesKind.localProbe,
        live: p,
        color: p.color,
      ),
    );
  }

  final cloudByCanon = <String, AllTempsSeriesCatalogEntry>{};

  void addCloudList(List<LiveProbeReading> probes, String provider) {
    for (final p in probes) {
      _putCloud(
        cloudByCanon,
        p.withProvider(
          (p.provider ?? '').trim().isEmpty ? provider : p.provider!,
        ),
      );
    }
  }

  addCloudList(s.probesCloud.thermoworksProbes, 'thermoworks');
  addCloudList(s.probesCloud.meaterProbes, 'meater');
  addCloudList(s.probesCloud.fireboardProbes, 'fireboard');
  addCloudList(s.probesCloud.typhurProbes, 'typhur');
  for (final p in vpsCloudProbes) {
    _putCloud(cloudByCanon, p);
  }

  final cloudEntries = cloudByCanon.values.toList()
    ..sort((a, b) => a.label.compareTo(b.label));
  out.addAll(cloudEntries);

  out.add(
    const AllTempsSeriesCatalogEntry(
      id: 'set',
      label: 'Set',
      kind: AllTempsSeriesKind.setpoint,
    ),
  );
  return out;
}

String historyKeyForCatalogEntry(AllTempsSeriesCatalogEntry e) {
  if (e.kind == AllTempsSeriesKind.chamber) return 'chamber';
  if (e.kind == AllTempsSeriesKind.firepot) return 'firepot';
  if (e.kind == AllTempsSeriesKind.setpoint) return 'set';
  return e.id;
}

String? preferredHistoryKeyForCanonical(
  String canon,
  List<AllTempsSeriesCatalogEntry> catalog,
) {
  AllTempsSeriesCatalogEntry? cloud;
  AllTempsSeriesCatalogEntry? local;
  for (final e in catalog) {
    final key = historyKeyForCatalogEntry(e);
    final c = AllTempsProbeIdentity.canonicalFromHistoryKey(key);
    if (c != canon) continue;
    if (e.kind == AllTempsSeriesKind.cloudProbe) cloud = e;
    if (e.kind == AllTempsSeriesKind.localProbe) local = e;
  }
  if (cloud != null) return historyKeyForCatalogEntry(cloud);
  if (local != null) return historyKeyForCatalogEntry(local);
  return null;
}

Set<String> remapProbeKeysToCatalog(
  Set<String> keys,
  List<AllTempsSeriesCatalogEntry> catalog,
) {
  final out = <String>{};
  for (final k in keys) {
    if (k == 'chamber' || k == 'firepot' || k == 'set') {
      out.add(k);
      continue;
    }
    final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(k) ??
        (AllTempsProbeLabels.looksLikeMac(k.trim())
            ? AllTempsProbeIdentity.canonicalProbeId(k)
            : null);
    if (canon == null) continue;
    final preferred = preferredHistoryKeyForCanonical(canon, catalog);
    if (preferred != null) {
      out.add(preferred);
      continue;
    }
    // Keep selected probes even when this snapshot has no reading yet
    // (cloud before VPS sync, meat jack with no tip). Dropping them here
    // used to wipe SharedPreferences on cold start.
    if (k.startsWith('cloud:')) {
      out.add(AllTempsProbeIdentity.cloudHistoryKey(canon));
      continue;
    }
    if (k.startsWith('local:') || isControllerMeatProbeKey(k)) {
      out.add(
        k.startsWith('local:')
            ? k
            : AllTempsProbeIdentity.localHistoryKey(canon),
      );
    }
  }
  return out;
}
