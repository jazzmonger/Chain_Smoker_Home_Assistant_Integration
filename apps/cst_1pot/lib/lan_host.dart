import 'ble/cs1pot_ble_constants.dart';

/// Jeff's bench BLE advert (CST1Pot-D3190) — not a generic default for other grills.
bool isBenchPlaceholderHost(String? raw) {
  if (raw == null || raw.trim().isEmpty) return false;
  final a = LanHost.stripLocalSuffix(raw).toLowerCase();
  final b = LanHost.stripLocalSuffix(Cs1PotBle.skipConnectHost).toLowerCase();
  return a == b;
}

/// LAN hostname helpers (must match firmware `cs1pot_device_identity.h`).
abstract final class LanHost {
  static final RegExp _macUnitHost = RegExp(
    r'^chainsmoker1pot-[0-9a-f]{5}$',
    caseSensitive: false,
  );

  static final RegExp _legacyUnitHost4 = RegExp(
    r'^chainsmoker1pot-[0-9a-f]{4}$',
    caseSensitive: false,
  );

  /// Split-MCU id: `cst1pot-` + last six hex digits of the radio Wi-Fi MAC.
  static final RegExp _splitUnitHost = RegExp(
    r'^cst1pot-[0-9a-f]{6}$',
    caseSensitive: false,
  );

  /// True for `cst1pot-` plus six hex digits. That radio has no broker on port 1883.
  static bool isSplitUnitHost(String host) {
    final b = stripLocalSuffix(host).toLowerCase();
    return b.isNotEmpty && _splitUnitHost.hasMatch(b);
  }

  /// Split 2-board stack: radio host `cst1pot-*.local` or portal id `*-cst1pot-*`.
  static bool isSplitRadioId(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    if (isSplitUnitHost(raw)) return true;
    if (Cs1PotBle.isSplitHost(raw)) return true;
    final id = esphomeDeviceName(stripLocalSuffix(raw.trim()));
    return _grillDeviceHost.hasMatch(id);
  }

  /// Named grill LAN host / portal id (`back-deck-cst1pot-83190`).
  static final RegExp _grillDeviceHost = RegExp(
    r'^[a-z0-9][a-z0-9-]*-cst1pot-[0-9a-f]{5}$',
    caseSensitive: false,
  );

  static final RegExp _ipv4 = RegExp(r'^(?:\d{1,3}\.){3}\d{1,3}$');

  static bool isIpv4(String host) {
    final t = stripLocalSuffix(host.trim());
    if (!_ipv4.hasMatch(t)) return false;
    final parts = t.split('.');
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return false;
    }
    return true;
  }

  static String stripLocalSuffix(String host) {
    var h = host.trim();
    if (h.toLowerCase().endsWith('.local')) {
      h = h.substring(0, h.length - 6);
    }
    return h;
  }

  static String withLocalSuffix(String host) {
    final base = stripLocalSuffix(host);
    if (base.isEmpty) return '';
    return '$base.local';
  }

  /// User-facing / mDNS hostname for the phone app.
  static String? normalizeDisplay(String? raw) {
    if (raw == null) return null;
    final base = stripLocalSuffix(raw);
    if (base.isEmpty) return null;
    if (isIpv4(base)) return base;
    final fromBle = Cs1PotBle.lanHostFromAdvert(base);
    if (fromBle != null) return fromBle;
    return withLocalSuffix(base);
  }

  /// Host string passed to HTTP (iOS resolves .local via mDNS).
  static String httpHost(String displayOrRaw) {
    final display = normalizeDisplay(displayOrRaw);
    if (display == null) return displayOrRaw.trim();
    return display;
  }

  /// ESPHome device name (no .local) for CFG LAN_HOST.
  static String esphomeDeviceName(String displayOrRaw) {
    return stripLocalSuffix(displayOrRaw).toLowerCase();
  }

  static bool isMacUnitHost(String host) {
    final b = stripLocalSuffix(host).toLowerCase();
    if (b.isEmpty || b.length > 23) return false;
    return _splitUnitHost.hasMatch(b) ||
        _macUnitHost.hasMatch(b) ||
        _legacyUnitHost4.hasMatch(b);
  }

  /// @deprecated Use [isMacUnitHost].
  static bool isLegacyMacHost(String host) => isMacUnitHost(host);

  static bool looksLikeUnitHost(String host) {
    final b = stripLocalSuffix(host).toLowerCase();
    if (b.isEmpty || b.length > 23) return false;
    return isMacUnitHost(b) || _grillDeviceHost.hasMatch(b);
  }

  /// Hostname or device id, not a name the user picked (Smoker #1, Front Deck).
  static bool isHardwareIdLabel(String name, [String? deviceId]) {
    final n = stripLocalSuffix(name.trim()).toLowerCase();
    if (n.isEmpty) return true;
    if (looksLikeUnitHost(n) || isMacUnitHost(n)) return true;
    if (n.startsWith('chainsmoker') || n.startsWith('cst1pot-')) return true;
    final id = deviceId?.trim() ?? '';
    if (id.isEmpty) return false;
    return deviceIdsMatch(n, id) ||
        esphomeDeviceName(n) == esphomeDeviceName(id);
  }

  /// Pre-2026 portal API used 4 hex (Wi-Fi MAC bytes 4-5 only). Same grill as [id].
  static String? legacyFourHexPortalId(String deviceId) {
    final b = stripLocalSuffix(deviceId).toLowerCase();
    final m = RegExp(r'^chainsmoker1pot-([0-9a-f]{5})$').firstMatch(b);
    if (m == null) return null;
    return 'chainsmoker1pot-${m.group(1)!.substring(1)}';
  }

  /// Same grill across portal id, saved host, and registry profile ids.
  static String? grillMacSuffix5(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final b = esphomeDeviceName(raw).toLowerCase();
    if (!b.contains('cst1pot') && !b.startsWith('chainsmoker1pot-')) {
      return null;
    }
    final m = RegExp(r'([0-9a-f]{5})$').firstMatch(b);
    return m?.group(1);
  }

  /// Six hex digits shown during phone onboarding (split `cst1pot-` id or 6-char BLE advert).
  static String? grillMacSuffix6(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    final adv6 = RegExp(
      r'^CST1Pot-([0-9A-Fa-f]{6})$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (adv6 != null) {
      return adv6.group(1)!.toUpperCase();
    }
    final splitAdv = RegExp(
      r'^cst1pot-([0-9a-f]{6})$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (splitAdv != null) {
      return splitAdv.group(1)!.toUpperCase();
    }
    final b = esphomeDeviceName(trimmed).toLowerCase();
    if (_splitUnitHost.hasMatch(b)) {
      return b.substring('cst1pot-'.length).toUpperCase();
    }
    if (b.contains('cst1pot') || b.startsWith('chainsmoker1pot-')) {
      final tail6 = RegExp(r'([0-9a-f]{6})$').firstMatch(b);
      if (tail6 != null) {
        return tail6.group(1)!.toUpperCase();
      }
    }
    final five = grillMacSuffix5(raw);
    if (five != null && five.length == 5) {
      return five.toUpperCase();
    }
    return null;
  }

  /// Last five hex digits of the split radio id (`cst1pot-` + six hex from MAC).
  static String? splitRadioMacSuffix5(String? splitId) {
    if (splitId == null || splitId.trim().isEmpty) return null;
    final id = esphomeDeviceName(splitId).toLowerCase();
    if (!_splitUnitHost.hasMatch(id)) return null;
    final six = id.substring('cst1pot-'.length);
    if (six.length != 6) return null;
    return six.substring(1);
  }

  static bool _splitIdMatchesLegacyMonolith(String splitId, String legacyId) {
    final fiveFromSplit = splitRadioMacSuffix5(splitId);
    final fiveLegacy = grillMacSuffix5(legacyId);
    return fiveFromSplit != null &&
        fiveLegacy != null &&
        fiveFromSplit == fiveLegacy;
  }

  static bool deviceIdsMatch(String? a, String? b) {
    if (a == null || b == null) return false;
    final ta = a.trim();
    final tb = b.trim();
    if (ta.isEmpty || tb.isEmpty) return false;
    final ka = normalizeDeviceId(ta) ?? esphomeDeviceName(ta).toLowerCase();
    final kb = normalizeDeviceId(tb) ?? esphomeDeviceName(tb).toLowerCase();
    if (ka == kb) return true;
    if (_splitUnitHost.hasMatch(ka) && _splitUnitHost.hasMatch(kb)) {
      return false;
    }
    if (_splitUnitHost.hasMatch(ka) && _macUnitHost.hasMatch(kb)) {
      return _splitIdMatchesLegacyMonolith(ka, kb);
    }
    if (_splitUnitHost.hasMatch(kb) && _macUnitHost.hasMatch(ka)) {
      return _splitIdMatchesLegacyMonolith(kb, ka);
    }
    final sa = grillMacSuffix5(ta);
    final sb = grillMacSuffix5(tb);
    return sa != null && sa == sb;
  }

  /// Normalize portal / BLE / saved ids to `chainsmoker1pot-xxxxx`.
  static String? normalizeDeviceId(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    return canonicalUnitHost(
      savedHost: raw,
      mqttDeviceId: raw,
      grillLanHostname: raw,
    );
  }

  /// Portal / cloud device id (`chainsmoker1pot-` + 5 hex MAC suffix).
  static String? canonicalUnitHost({
    String? savedHost,
    String? mqttDeviceId,
    String? grillLanHostname,
  }) {
    final sources = <String>[];
    void add(String? raw) {
      if (raw == null || raw.trim().isEmpty) return;
      final t = raw.trim();
      if (!sources.contains(t)) sources.add(t);
    }
    // Firmware / NVS beat a stale phone saved host (e.g. bench placeholder).
    add(grillLanHostname);
    add(mqttDeviceId);
    final saved = isBenchPlaceholderHost(savedHost) ? null : savedHost;
    add(saved);

    for (final raw in sources) {
      final id = esphomeDeviceName(raw);
      if (_splitUnitHost.hasMatch(id)) return id;
      if (_macUnitHost.hasMatch(id)) return id;
    }
    for (final raw in sources) {
      final fromBle = Cs1PotBle.lanHostFromAdvert(raw);
      if (fromBle != null) {
        final id = esphomeDeviceName(fromBle);
        if (_macUnitHost.hasMatch(id)) return id;
      }
    }
    for (final raw in sources) {
      final id = esphomeDeviceName(raw);
      if (_legacyUnitHost4.hasMatch(id)) return id;
    }
    for (final raw in sources) {
      final id = esphomeDeviceName(raw);
      if (_grillDeviceHost.hasMatch(id)) return id;
    }
    return null;
  }

  /// Device id for CFG MQTT_ID (`chainsmoker1pot-XXXXX`, no `.local`).
  static String? mqttDeviceIdFromDisplayHost(String? displayHost) {
    if (displayHost == null || displayHost.trim().isEmpty) return null;
    final id = esphomeDeviceName(displayHost);
    return isMacUnitHost(id) ? id : null;
  }

  /// Order to try when connecting on the LAN.
  static List<String> connectCandidates({
    required String savedHost,
    String? lastLanIp,
    bool hostnameBeforeStoredIp = false,
  }) {
    final seen = <String>{};
    final out = <String>[];

    void add(String? h) {
      if (h == null) return;
      final t = h.trim();
      if (t.isEmpty || seen.contains(t)) return;
      seen.add(t);
      out.add(t);
    }

    final display = normalizeDisplay(savedHost);
    if (hostnameBeforeStoredIp) {
      if (display != null) {
        add(display);
        add(stripLocalSuffix(display));
      } else {
        add(savedHost.trim());
      }
      if (lastLanIp != null && lastLanIp.trim().isNotEmpty) {
        add(lastLanIp.trim());
      }
    } else {
      if (lastLanIp != null && lastLanIp.trim().isNotEmpty) {
        add(lastLanIp.trim());
      }
      if (display != null) {
        add(display);
        add(stripLocalSuffix(display));
      } else {
        add(savedHost.trim());
      }
    }

    final legacy = savedHost.trim().toLowerCase();
    if (legacy.contains('chain-smoker-1pot')) {
      add('chain-smoker-1pot.local');
      add('chain-smoker-1pot');
    }

    final ips = <String>[];
    final names = <String>[];
    for (final h in out) {
      if (LanHost.isIpv4(h)) {
        ips.add(h);
      } else {
        names.add(h);
      }
    }
    return [...ips, ...names];
  }
}
