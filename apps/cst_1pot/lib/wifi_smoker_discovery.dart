import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';
import 'app_setup_store.dart';
import 'controller_registry.dart';
import 'controller_lan_probe.dart';
import 'lan_host.dart';
import 'tailscale_platform.dart';
import 'two_cpu_transport.dart';

/// A CST 1-Pot found on the local Wi-Fi via Bonjour/mDNS.
@immutable
class WifiSmoker {
  const WifiSmoker({
    required this.hostname,
    required this.ip,
    required this.name,
    this.firmware,
    this.viaCstService = false,
    this.splitMcu = false,
  });

  /// LAN hostname without `.local` (e.g. `chainsmoker1pot-2cce0`).
  final String hostname;
  final String ip;

  /// Display name (TXT `name`, else hostname).
  final String name;
  final String? firmware;

  /// True when found via `_cst1pot._tcp` (new firmware), false for ESPHome fallback.
  final bool viaCstService;

  /// Bonjour TXT `split_mcu=1` — the radio is a separate chip. Cook is LAN MQTT.
  final bool splitMcu;
}

/// Browses `_cst1pot._tcp` and falls back to `_esphomelib._tcp` filtered to
/// CST 1-Pot hostnames, so grills on older firmware still show up.
class WifiSmokerDiscovery {
  static const String cstType = '_cst1pot._tcp';
  static const String esphomeType = '_esphomelib._tcp';

  final ValueNotifier<List<WifiSmoker>> controllers = ValueNotifier(const []);
  final ValueNotifier<bool> scanning = ValueNotifier(false);

  final Map<String, WifiSmoker> _byHost = {};
  final List<BonsoirDiscovery> _discoveries = [];
  final List<StreamSubscription<BonsoirDiscoveryEvent>> _subs = [];
  Timer? _stopTimer;

  static bool isCstHostname(String host) {
    final h = LanHost.stripLocalSuffix(host).toLowerCase();
    return h.startsWith('chainsmoker1pot') ||
        h.startsWith('cst1pot-') ||
        h.contains('-cst1pot-');
  }

  /// [allowSavedHostFallback] — unicast resolve of a saved hostname (can show
  /// stale IPs after factory reset). Off during mandatory Bluetooth setup.
  Future<void> scan({
    Duration window = const Duration(seconds: 15),
    bool allowSavedHostFallback = true,
  }) async {
    await stop();
    _byHost.clear();
    controllers.value = const [];
    scanning.value = true;
    // iOS 14+: Bonjour browse returns nothing until Local Network is allowed.
    await TailscalePlatform.primeLocalNetwork();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        if (allowSavedHostFallback) {
          await _fallbackResolveSavedHost();
          await _fallbackResolveRegistryProfiles();
        }
        final rows = await TailscalePlatform.browseWifiSmokers(timeout: window);
        for (final row in rows) {
          _mergeNativeRow(row, publish: false);
        }
        if (allowSavedHostFallback && _byHost.isEmpty) {
          await _fallbackResolveSavedHost();
          await _fallbackResolveRegistryProfiles();
        }
        await _dropUnreachableSmokers();
      } catch (e) {
        debugPrint('WifiSmokerDiscovery native browse failed: $e');
      } finally {
        scanning.value = false;
      }
      return;
    }
    for (final type in const [cstType, esphomeType]) {
      try {
        final d = BonsoirDiscovery(type: type);
        await d.initialize();
        final sub = d.eventStream!.listen((event) {
          switch (event) {
            case BonsoirDiscoveryServiceFoundEvent():
              event.service.resolve(d.serviceResolver);
            case BonsoirDiscoveryServiceResolvedEvent():
              _onResolved(event.service, type == cstType);
            case BonsoirDiscoveryServiceUpdatedEvent():
              _onResolved(event.service, type == cstType);
            default:
              break;
          }
        });
        _discoveries.add(d);
        _subs.add(sub);
        await d.start();
      } catch (e) {
        debugPrint('WifiSmokerDiscovery $type failed: $e');
      }
    }
    _stopTimer = Timer(window, () async {
      if (allowSavedHostFallback) {
        await _fallbackResolveRegistryProfiles();
      }
      await _finishBonsoirScan();
    });
  }

  Future<void> _finishBonsoirScan() async {
    await _dropUnreachableSmokers();
    await stop();
  }

  /// Bonjour can list stale services; only show controllers answering on LAN.
  Future<void> _dropUnreachableSmokers() async {
    if (_byHost.isEmpty) return;
    final keys = _byHost.keys.toList();
    for (final key in keys) {
      final s = _byHost[key]!;
      if (!await ControllerLanProbe.tcpReachable(
        s.ip,
        splitUnit: s.splitMcu,
        timeout: const Duration(milliseconds: 1500),
      )) {
        _byHost.remove(key);
      }
    }
    _publishSmokerList();
  }

  void _publishSmokerList() {
    final list = _byHost.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    controllers.value = List.unmodifiable(list);
  }

  void _onResolved(BonsoirService s, bool viaCst) {
    final rawHost = (s.hostname ?? s.attributes['id'] ?? s.name).trim();
    final host = LanHost.stripLocalSuffix(
      rawHost.endsWith('.') ? rawHost.substring(0, rawHost.length - 1) : rawHost,
    ).toLowerCase();
    final instance = s.name.toLowerCase();
    if (!viaCst && !isCstHostname(host) && !isCstHostname(instance)) return;
    if (viaCst && s.attributes['model'] != null && s.attributes['model'] != '1pot') {
      return;
    }
    var ip = s.hostAddresses.firstWhere(LanHost.isIpv4, orElse: () => '');
    if (ip.isEmpty) {
      unawaited(_resolveIpv4Later(host, viaCst, s));
      return;
    }
    final key = host.isNotEmpty ? host : ip;
    final prev = _byHost[key];
    if (prev != null && prev.viaCstService && !viaCst) return;
    final txtName = s.attributes['name']?.trim();
    _byHost[key] = WifiSmoker(
      hostname: host.isNotEmpty ? host : s.name,
      ip: ip,
      name: (txtName != null && txtName.isNotEmpty && txtName != 'Chain Smoker 1-Pot')
          ? txtName
          : (host.isNotEmpty ? host : s.name),
      firmware: s.attributes['fw'] ?? s.attributes['project_version'],
      viaCstService: viaCst,
      splitMcu: TwoCpuTransport.bonjourReportsSplitMcu(s.attributes),
    );
    _publishSmokerList();
  }

  /// When multicast browse is blocked, unicast mDNS resolve of a saved host may still work.
  Future<void> _fallbackResolveSavedHost() async {
    final trusted = await AppSetupStore.loadTrustedHost();
    final saved = await AppSetupStore.loadHost();
    for (final raw in [trusted, saved]) {
      if (raw == null || raw.trim().isEmpty) continue;
      final id = LanHost.esphomeDeviceName(raw);
      if (!isCstHostname(id)) continue;
      final ip = await TailscalePlatform.resolveLanIpv4(
        LanHost.withLocalSuffix(id),
      );
      if (ip == null || !LanHost.isIpv4(ip)) continue;
      _mergeNativeRow({
        'hostname': id,
        'ip': ip,
        'name': id,
        'fw': '',
        'viaCst': true,
      }, publish: false);
      return;
    }
  }

  /// Every saved multi-controller profile + verified LAN IP (re-link without BLE).
  Future<void> _fallbackResolveRegistryProfiles() async {
    await ControllerRegistry.instance.ensureLoaded();
    for (final p in ControllerRegistry.instance.profiles) {
      final id = LanHost.normalizeDeviceId(p.deviceId) ?? p.deviceId.trim();
      if (id.isEmpty) continue;
      final label = p.label;
      final key = id.toLowerCase();
      if (_byHost.containsKey(key)) continue;
      final verified =
          await AppSetupStore.loadVerifiedLanIpForDevice(p.deviceId);
      final candidates = <String>{
        if (verified != null && verified.trim().isNotEmpty) verified.trim(),
        if (p.discoveredLanIp != null && p.discoveredLanIp!.trim().isNotEmpty)
          p.discoveredLanIp!.trim(),
        if (p.manualLanIp != null && p.manualLanIp!.trim().isNotEmpty)
          p.manualLanIp!.trim(),
      };
      final stored = await AppSetupStore.loadLastLanIpForDevice(p.deviceId);
      if (stored != null && stored.trim().isNotEmpty) {
        candidates.add(stored.trim());
      }
      final split = ControllerLanProbe.profileIsSplitUnit(
        deviceId: p.deviceId,
        lanHost: p.lanHost,
      );
      var merged = false;
      for (final ip in candidates) {
        if (!LanHost.isIpv4(ip)) continue;
        if (!await ControllerLanProbe.tcpReachable(ip, splitUnit: split)) {
          continue;
        }
        _mergeNativeRow({
          'hostname': id,
          'ip': ip,
          'name': label,
          'fw': '',
          'viaCst': true,
        }, publish: false);
        merged = true;
        break;
      }
      if (merged) continue;
      final hostRaw = (p.lanHost ?? id).trim();
      if (hostRaw.isEmpty) continue;
      final host = LanHost.stripLocalSuffix(
        LanHost.normalizeDisplay(hostRaw) ?? hostRaw,
      ).toLowerCase();
      if (!isCstHostname(host)) continue;
      final ip = await TailscalePlatform.resolveLanIpv4(
        LanHost.withLocalSuffix(host),
      );
      if (ip == null || !LanHost.isIpv4(ip)) continue;
      final splitHost = ControllerLanProbe.profileIsSplitUnit(
        deviceId: id,
        lanHost: host,
      );
      if (!await ControllerLanProbe.tcpReachable(ip, splitUnit: splitHost)) {
        continue;
      }
      _mergeNativeRow({
        'hostname': host,
        'ip': ip,
        'name': label,
        'fw': '',
        'viaCst': true,
      }, publish: false);
    }
    _publishSmokerList();
  }

  void _mergeNativeRow(Map<String, dynamic> row, {bool publish = true}) {
    final host = (row['hostname'] as String? ?? '').trim().toLowerCase();
    final ip = (row['ip'] as String? ?? '').trim();
    if (host.isEmpty || !LanHost.isIpv4(ip)) return;
    if (!isCstHostname(host)) return;
    final viaCst = row['viaCst'] == true;
    final prev = _byHost[host];
    if (prev != null && prev.viaCstService && !viaCst) return;
    final name = (row['name'] as String? ?? '').trim();
    final fw = (row['fw'] as String? ?? '').trim();
    _byHost[host] = WifiSmoker(
      hostname: host,
      ip: ip,
      name: name.isNotEmpty ? name : host,
      firmware: fw.isEmpty ? null : fw,
      viaCstService: viaCst,
    );
    if (publish) _publishSmokerList();
  }

  Future<void> _resolveIpv4Later(
    String host,
    bool viaCst,
    BonsoirService s,
  ) async {
    if (host.isEmpty) return;
    final ip = await TailscalePlatform.resolveLanIpv4(host);
    if (ip == null || !LanHost.isIpv4(ip)) return;
    _onResolvedWithIp(s, viaCst, host, ip);
  }

  void _onResolvedWithIp(
    BonsoirService s,
    bool viaCst,
    String host,
    String ip,
  ) {
    final key = host.isNotEmpty ? host : ip;
    final prev = _byHost[key];
    if (prev != null && prev.viaCstService && !viaCst) return;
    final txtName = s.attributes['name']?.trim();
    _byHost[key] = WifiSmoker(
      hostname: host.isNotEmpty ? host : s.name,
      ip: ip,
      name: (txtName != null && txtName.isNotEmpty && txtName != 'Chain Smoker 1-Pot')
          ? txtName
          : (host.isNotEmpty ? host : s.name),
      firmware: s.attributes['fw'] ?? s.attributes['project_version'],
      viaCstService: viaCst,
      splitMcu: TwoCpuTransport.bonjourReportsSplitMcu(s.attributes),
    );
    _publishSmokerList();
  }

  Future<void> stop() async {
    _stopTimer?.cancel();
    _stopTimer = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    for (final d in _discoveries) {
      try {
        await d.stop();
      } catch (_) {}
    }
    _discoveries.clear();
    scanning.value = false;
  }

  void dispose() {
    unawaited(stop());
    controllers.dispose();
    scanning.dispose();
  }
}
