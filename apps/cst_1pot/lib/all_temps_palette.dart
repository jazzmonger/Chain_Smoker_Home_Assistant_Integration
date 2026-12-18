import 'all_temps_probe_identity.dart';
import 'all_temps_probe_labels.dart';
import 'all_temps_series_catalog.dart';

class AllTempsPaletteRow {
  const AllTempsPaletteRow({
    required this.key,
    required this.label,
    this.catalog,
    this.source = '',
    this.reading = '',
  });

  final String key;
  final String label;
  final AllTempsSeriesCatalogEntry? catalog;
  final String source;

  /// Live temperature already formatted for the menu, just left of [source].
  /// Empty hides it. `--` means this row has no reading.
  final String reading;

  bool get isSet => key == 'set';
}

/// P1-P4 on the controller. Five characters.
const int controllerProbeNameMaxChars = 5;

/// Cloud probe names the Temps menu can rename. Ten characters.
const int internalProbeNameMaxChars = 10;

/// Blank restores the default label. Longer text is cut to [maxChars].
String? sanitizeProbeName(String raw, int maxChars) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.length <= maxChars) return s;
  return s.substring(0, maxChars);
}

String? sanitizeControllerProbeName(String raw) =>
    sanitizeProbeName(raw, controllerProbeNameMaxChars);

String? sanitizeInternalProbeName(String raw) =>
    sanitizeProbeName(raw, internalProbeNameMaxChars);

String internalProbeLabel(String key, Map<String, String> names) {
  final custom = names[key];
  if (custom != null) {
    final clean = sanitizeControllerProbeName(custom);
    if (clean != null) return clean;
  }
  for (final slot in controllerMeatProbeSlots) {
    if (slot.$1 == key) return slot.$2;
  }
  return key;
}

/// User-facing integration name for the Temps + menu.
String tempsIntegrationLabel(String? provider) {
  switch ((provider ?? '').trim().toLowerCase()) {
    case 'meater':
      return 'Meater';
    case 'thermoworks':
    case 'rfx':
      return 'RFX';
    case 'fireboard':
      return 'FireBoard';
    case 'typhur':
      return 'Typhur';
    default:
      return '';
  }
}

const allTempsDefaultPalette = {
  'chamber',
  'firepot',
  'set',
  'local:meat1',
  'local:meat2',
  'local:meat3',
  'local:meat4',
};

/// Controller jack slots. Ids match firmware `probe_id` meat1..meat4.
const controllerMeatProbeSlots = <(String, String)>[
  ('local:meat1', 'P1'),
  ('local:meat2', 'P2'),
  ('local:meat3', 'P3'),
  ('local:meat4', 'P4'),
];

bool isControllerMeatProbeKey(String key) {
  for (final slot in controllerMeatProbeSlots) {
    if (slot.$1 == key) return true;
  }
  return false;
}

/// Stable order: chamber, firepot, other probes (sorted), set last.
/// [menuMode]: dropdown always lists chamber, firepot, and set; pills only show [palette] keys.
List<AllTempsPaletteRow> buildAllTempsPaletteRows({
  required Set<String> palette,
  required List<AllTempsSeriesCatalogEntry> catalog,
  bool menuMode = false,
  bool includeFirepot = true,
}) {
  final normalized = AllTempsProbeIdentity.normalizeHistoryKeySet(palette);
  final defaults = includeFirepot
      ? allTempsDefaultPalette
      : const {'chamber', 'set'};
  final visibleKeys = menuMode ? {...normalized, ...defaults} : normalized;
  if (!includeFirepot) visibleKeys.remove('firepot');
  final byKey = <String, AllTempsSeriesCatalogEntry>{
    for (final e in catalog) historyKeyForCatalogEntry(e): e,
  };
  final rows = <AllTempsPaletteRow>[];
  void add(String key) {
    if (!visibleKeys.contains(key)) return;
    final cat = byKey[key];
    rows.add(
      AllTempsPaletteRow(
        key: key,
        label: cat?.label ??
            AllTempsProbeIdentity.friendlyLabelForHistoryKey(key),
        catalog: cat,
      ),
    );
  }

  add('chamber');
  add('firepot');
  if (menuMode) {
    for (final slot in controllerMeatProbeSlots) {
      final cat = byKey[slot.$1];
      rows.add(
        AllTempsPaletteRow(
          key: slot.$1,
          label: slot.$2,
          catalog: cat,
        ),
      );
    }
  }
  final probes = normalized
      .where((k) => k != 'chamber' && k != 'firepot' && k != 'set')
      .toList()
    ..sort((a, b) => AllTempsProbeIdentity.friendlyLabelForHistoryKey(a)
        .compareTo(AllTempsProbeIdentity.friendlyLabelForHistoryKey(b)));
  final seenCanon = <String>{};
  for (final k in probes) {
    final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(k);
    if (menuMode && isControllerMeatProbeKey(k)) continue;
    if (canon != null) {
      if (seenCanon.contains(canon)) continue;
      seenCanon.add(canon);
    }
    add(k);
  }
  add('set');
  return rows;
}

/// + menu order: keys on [palette] (active pills) first, then the rest.
/// Membership uses normalized keys so casing / alias forms stay consistent.
List<AllTempsPaletteRow> partitionAllTempsMenuRows(
  List<AllTempsPaletteRow> rows,
  Set<String> palette,
) {
  final added = <AllTempsPaletteRow>[];
  final available = <AllTempsPaletteRow>[];
  for (final row in rows) {
    if (AllTempsProbeIdentity.paletteContainsKey(palette, row.key)) {
      added.add(row);
    } else {
      available.add(row);
    }
  }
  return [...added, ...available];
}

/// Integration probes not yet on the palette (one row per canonical id).
List<AllTempsPaletteRow> buildAllTempsCatalogExtras({
  required Set<String> palette,
  required List<AllTempsSeriesCatalogEntry> catalog,
}) {
  final normalized = AllTempsProbeIdentity.normalizeHistoryKeySet(palette);
  final out = <AllTempsPaletteRow>[];
  final seenCanon = <String>{};
  for (final e in catalog) {
    if (e.kind == AllTempsSeriesKind.setpoint) continue;
    if (e.kind == AllTempsSeriesKind.chamber ||
        e.kind == AllTempsSeriesKind.firepot) {
      continue;
    }
    final key = historyKeyForCatalogEntry(e);
    if (isControllerMeatProbeKey(key)) continue;
    final canon = AllTempsProbeIdentity.canonicalFromHistoryKey(key);
    if (canon != null) {
      if (seenCanon.contains(canon)) continue;
      if (AllTempsProbeIdentity.paletteContainsCanonical(normalized, canon)) {
        continue;
      }
      seenCanon.add(canon);
    } else if (normalized.contains(key)) {
      continue;
    }
    out.add(
      AllTempsPaletteRow(
        key: key,
        label: e.label,
        catalog: e,
      ),
    );
  }
  out.sort((a, b) => a.label.compareTo(b.label));
  return out;
}

/// + menu: Internal first, then Meater, RFX, FireBoard, and Typhur.
List<AllTempsPaletteRow> buildAllTempsMenuRows({
  required List<AllTempsSeriesCatalogEntry> catalog,
  bool includeFirepot = true,
}) {
  final byKey = <String, AllTempsSeriesCatalogEntry>{
    for (final e in catalog) historyKeyForCatalogEntry(e): e,
  };
  AllTempsPaletteRow internal(String key, String label) {
    return AllTempsPaletteRow(
      key: key,
      label: label,
      catalog: byKey[key],
      source: 'Internal',
    );
  }

  final rows = <AllTempsPaletteRow>[
    internal('chamber', 'Chamber'),
    if (includeFirepot) internal('firepot', 'Fire'),
    for (final slot in controllerMeatProbeSlots)
      internal(slot.$1, slot.$2),
    internal('set', 'Set'),
  ];

  final grouped = <String, List<AllTempsPaletteRow>>{
    'Meater': [],
    'RFX': [],
    'FireBoard': [],
    'Typhur': [],
  };
  final seen = <String>{};
  for (final e in catalog) {
    if (e.kind != AllTempsSeriesKind.cloudProbe) continue;
    final key = historyKeyForCatalogEntry(e);
    if (!seen.add(key)) continue;
    final source = tempsIntegrationLabel(e.live?.provider);
    if (!grouped.containsKey(source)) continue;
    final label = AllTempsProbeLabels.stripRemoteWord(e.label);
    if (label.isEmpty) continue;
    grouped[source]!.add(
      AllTempsPaletteRow(
        key: key,
        label: label,
        catalog: e,
        source: source,
      ),
    );
  }
  for (final source in const ['Meater', 'RFX', 'FireBoard', 'Typhur']) {
    final group = grouped[source]!
      ..sort((a, b) => a.label.compareTo(b.label));
    rows.addAll(group);
  }
  return rows;
}

/// Point a selected probe at the current catalog key when that probe is present.
/// A probe missing from this snapshot stays selected.
Set<String> reconcileAllTempsSeriesKeys(
  Set<String> keys,
  List<AllTempsSeriesCatalogEntry> catalog,
) {
  var out = AllTempsProbeIdentity.normalizeHistoryKeySet(keys);
  out = remapProbeKeysToCatalog(out, catalog);
  return out;
}

/// Which cloud probes to turn on when a portal list arrives.
///
/// A probe already in [known] stays as the user left it. The first portal
/// list after a saved selection is marked known and is not turned on.
/// A portal list when the phone has never stored a cloud choice is turned
/// on once. A probe that shows up later is turned on once.
class CloudProbeAdoptPlan {
  const CloudProbeAdoptPlan({required this.add, required this.known});

  final Set<String> add;
  final Set<String> known;
}

CloudProbeAdoptPlan planCloudProbeAdoption({
  required Set<String> palette,
  required Set<String> known,
  required Set<String> dismissed,
  required Iterable<String> catalogCloudKeys,
  required bool hadSavedPalette,
}) {
  final paletteNorm = AllTempsProbeIdentity.normalizeHistoryKeySet(palette);
  final knownNorm = AllTempsProbeIdentity.normalizeHistoryKeySet(known);
  final dismissedNorm = AllTempsProbeIdentity.normalizeHistoryKeySet(dismissed);
  final clouds = AllTempsProbeIdentity.normalizeHistoryKeySet(catalogCloudKeys)
      .where((k) => k.startsWith('cloud:'))
      .toSet();
  final nextKnown = {...knownNorm};
  final savedHasCloud = paletteNorm.any((k) => k.startsWith('cloud:'));
  if (knownNorm.isEmpty &&
      hadSavedPalette &&
      savedHasCloud &&
      clouds.isNotEmpty) {
    nextKnown.addAll(clouds);
    nextKnown.addAll(paletteNorm.where((k) => k.startsWith('cloud:')));
    return CloudProbeAdoptPlan(add: const {}, known: nextKnown);
  }
  final add = <String>{};
  for (final key in clouds) {
    if (nextKnown.contains(key)) continue;
    nextKnown.add(key);
    if (dismissedNorm.contains(key)) continue;
    if (paletteNorm.contains(key)) continue;
    add.add(key);
  }
  nextKnown.addAll(paletteNorm.where((k) => k.startsWith('cloud:')));
  return CloudProbeAdoptPlan(add: add, known: nextKnown);
}
