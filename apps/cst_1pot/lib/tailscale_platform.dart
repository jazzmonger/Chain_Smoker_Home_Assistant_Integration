import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'lan_host.dart';
import 'lan_ipv4_lookup_stub.dart'
    if (dart.library.io) 'lan_ipv4_lookup_io.dart';
import 'link_trace.dart';
import 'tailnet_host.dart';
import 'tailscale_remote_provision.dart';

/// In-app Tailscale node (userspace). Not the separate Tailscale app.
class PhoneTunnelResult {
  const PhoneTunnelResult({
    required this.up,
    this.ips = '',
    this.message = '',
  });

  final bool up;
  final String ips;
  final String message;

  static PhoneTunnelResult fromMap(Object? raw) {
    if (raw is! Map) {
      return const PhoneTunnelResult(up: false, message: 'phone tunnel failed');
    }
    final err = raw['error'] is String ? raw['error'] as String : '';
    final ips = raw['ips'] is String ? raw['ips'] as String : '';
    return PhoneTunnelResult(up: raw['ok'] == true, ips: ips, message: err);
  }
}

/// Result of a direct HTTP reachability check to the grill on tailnet.
class TailnetDirectProbe {
  const TailnetDirectProbe({
    required this.reachable,
    this.statusCode,
    this.usedNativeChannel = false,
  });

  final bool reachable;
  final int? statusCode;
  final bool usedNativeChannel;
}

/// iOS native probe (URLSession) with Dart HTTP fallback on other platforms.
abstract final class TailscalePlatform {
  static const _channel = MethodChannel('com.chainsmoker.cst1pot/tailscale');

  /// iOS 14+: triggers Local Network permission / Bonjour browse before LAN HTTP.
  static Future<void> primeLocalNetwork() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _channel.invokeMethod<void>('primeLocalNetwork');
    } catch (_) {
      // Best-effort.
    }
  }

  /// mDNS A record for a controller `.local` hostname.
  /// iOS uses getaddrinfo. Android uses the system resolver.
  static Future<String?> resolveLanIpv4(String host) async {
    final h = host.trim();
    if (h.isEmpty) return null;
    if (LanHost.isIpv4(h)) return h;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final raw = await _channel.invokeMethod<Object?>('resolveLanIpv4', {
          'host': h,
        });
        if (raw is String && raw.isNotEmpty) return raw;
      } catch (_) {}
    }
    return lookupLanIpv4(h);
  }

  /// NetService browse for `_cst1pot._tcp` / filtered `_esphomelib._tcp`.
  static Future<List<Map<String, dynamic>>> browseWifiSmokers({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return [];
    try {
      final raw = await _channel
          .invokeMethod<Object?>('browseWifiSmokers', {
            'timeoutMs': timeout.inMilliseconds,
          })
          .timeout(timeout + const Duration(seconds: 2));
      if (raw is! List) return [];
      final out = <Map<String, dynamic>>[];
      for (final item in raw) {
        if (item is Map) {
          out.add(Map<String, dynamic>.from(item));
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// ESPHome `web_server` POST (iOS URLSession first — Dart POST can fail on LAN).
  static Future<int?> postDirectHttp({
    String? url,
    String? host,
    String? path,
    String body = 'ok=1',
    int port = 80,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final urlStr = url?.trim() ?? '';
    final h = host?.trim() ?? '';
    final p = path?.trim() ?? '';
    if (urlStr.isEmpty && (h.isEmpty || p.isEmpty)) return null;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final args = urlStr.isNotEmpty
            ? {
                'url': urlStr,
                'body': body,
                'timeoutMs': timeout.inMilliseconds,
              }
            : {
                'host': h,
                'port': port,
                'path': p,
                'body': body,
                'timeoutMs': timeout.inMilliseconds,
              };
        final raw = await _channel
            .invokeMethod<Object?>('postDirectHttp', args)
            .timeout(timeout + const Duration(seconds: 2));
        if (raw is Map) {
          final code = raw['statusCode'];
          if (code is int) return code;
          return int.tryParse('$code');
        }
      } on PlatformException {
        // Fall through to Dart HTTP.
      } on MissingPluginException {
        // Fall through.
      }
    }
    return null;
  }

  /// ESPHome `web_server` GET (iOS URLSession first — matches [postDirectHttp]).
  static Future<({int? statusCode, String body})> getDirectHttp({
    String? url,
    String? host,
    String? path,
    int port = 80,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final urlStr = url?.trim() ?? '';
    final h = host?.trim() ?? '';
    final p = path?.trim() ?? '';
    if (urlStr.isEmpty && (h.isEmpty || p.isEmpty)) {
      return (statusCode: null, body: '');
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        final args = urlStr.isNotEmpty
            ? {
                'url': urlStr,
                'timeoutMs': timeout.inMilliseconds,
              }
            : {
                'host': h,
                'port': port,
                'path': p,
                'timeoutMs': timeout.inMilliseconds,
              };
        final raw = await _channel
            .invokeMethod<Object?>('getDirectHttp', args)
            .timeout(timeout + const Duration(seconds: 2));
        if (raw is Map) {
          final code = raw['statusCode'];
          final status = code is int ? code : int.tryParse('$code');
          final body = raw['body'] is String ? raw['body'] as String : '';
          return (statusCode: status, body: body);
        }
      } on PlatformException {
        // Fall through to Dart HTTP.
      } on MissingPluginException {
        // Fall through.
      }
    }
    final uri = urlStr.isNotEmpty
        ? Uri.parse(urlStr)
        : Uri.parse('http://$h:$port$p');
    try {
      final response = await http.get(uri).timeout(timeout);
      return (statusCode: response.statusCode, body: response.body);
    } catch (_) {
      return (statusCode: null, body: '');
    }
  }

  static Future<TailnetDirectProbe> probeDirectHttp({
    required String host,
    int port = 80,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final h = host.trim();
    if (h.isEmpty) {
      return const TailnetDirectProbe(reachable: false);
    }
    // Tailscale iOS app routes URLSession; Dart HTTP often misses utun on LTE.
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        TailnetHost.isTailnetIpv4(h)) {
      final native = await _probeNativeHttp(host: h, port: port, timeout: timeout);
      if (native.reachable) return native;
    }
    final dart = await _probeDartHttp(host: h, port: port, timeout: timeout);
    if (dart.reachable) return dart;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final native = await _probeNativeHttp(host: h, port: port, timeout: timeout);
      if (native.reachable) return native;
    }
    return dart;
  }

  /// In-app tsnet node right now (not the Tailscale iOS VPN app).
  static Future<({bool up, String ips})> queryPhoneTunnelLive() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return (up: false, ips: '');
    }
    try {
      final raw = await _channel.invokeMethod<Object?>('phoneTunnelLiveStatus');
      if (raw is Map) {
        final ips = raw['ips'] is String ? raw['ips'] as String : '';
        return (up: raw['up'] == true, ips: ips);
      }
    } on PlatformException {
      // Ignore.
    } on MissingPluginException {
      // Ignore.
    }
    return (up: false, ips: '');
  }

  /// Tear down a stuck in-flight join (after Dart timeout).
  static Future<void> abortPhoneTunnel({bool wipeDisk = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _channel.invokeMethod<void>('abortTailnet', {
        'wipeDisk': wipeDisk,
      });
    } catch (_) {
      // Best-effort.
    }
  }

  /// Start the in-app Tailscale node. Identity is stored on the phone.
  static Future<PhoneTunnelResult> ensureNode({
    required String hostname,
    required String authKey,
    bool resetIdentity = false,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return const PhoneTunnelResult(
        up: false,
        message: 'phone tunnel runs on iOS',
      );
    }
    try {
      final keyNote = authKey.trim().isEmpty
          ? 'resume disk node'
          : 'key ${TailscaleRemoteProvision.maskAuthKey(authKey)}';
      final raw = await _channel
          .invokeMethod<Object?>('ensureTailnet', {
            'hostname': hostname,
            'authKey': authKey,
            'resetIdentity': resetIdentity,
          })
          .timeout(const Duration(seconds: 90));
      final parsed = PhoneTunnelResult.fromMap(raw);
      final reused = raw is Map && raw['reused'] == true;
      final restarted = raw is Map && raw['restarted'] == true;
      if (parsed.up && reused) {
        // Running node reused: no TsnetUp, same node + disco key. Not logged
        // (this runs every few seconds as a health check).
      } else if (parsed.up) {
        LinkTrace.instance.enroll(
          'native TsnetUp ok: $hostname ($keyNote) ips=${parsed.ips.isEmpty ? "(pending)" : parsed.ips}'
          '${restarted ? " — node was RESTARTED (new disco key; grill re-learns it on its next netmap)" : " — node started"}',
        );
      } else {
        LinkTrace.instance.enroll(
          'native TsnetUp fail: $hostname ${parsed.message}',
        );
      }
      return parsed;
    } on TimeoutException {
      LinkTrace.instance.enroll('native TsnetUp timed out (90s) for $hostname');
      await abortPhoneTunnel();
      return const PhoneTunnelResult(up: false, message: 'phone tunnel timed out');
    } on PlatformException catch (e) {
      LinkTrace.instance.enroll(
        'native TsnetUp error: $hostname ${e.message ?? e.code}',
      );
      return PhoneTunnelResult(up: false, message: e.message ?? 'phone tunnel failed');
    } on MissingPluginException {
      return const PhoneTunnelResult(up: false, message: 'phone tunnel is not in this build');
    }
  }

  /// Local port that carries TCP to [host]:[port] inside the phone tunnel.
  /// Last native bridge dial (ok/failed/timed out, bytes from grill) and the
  /// grill peer as the in-app node sees it. For the Link log.
  static Future<String> bridgeDiag(String host) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return '';
    try {
      final raw = await _channel
          .invokeMethod<Object?>('tailnetBridgeDiag', {'host': host})
          .timeout(const Duration(seconds: 5));
      if (raw is Map) {
        return 'last ${raw['lastDial'] ?? '?'} | now ${raw['peer'] ?? '?'}';
      }
    } catch (e) {
      return 'diag failed: $e';
    }
    return '';
  }

  static Future<({int? port, String error, bool relay})> openBridge({
    required String host,
    int port = 1883,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return (port: null, error: 'phone tunnel runs on iOS', relay: false);
    }
    try {
      final raw = await _channel
          .invokeMethod<Object?>('openTailnetBridge', {
            'host': host,
            'port': port,
          })
          // Native waits up to 10 s for the grill peer before opening the bridge.
          .timeout(const Duration(seconds: 20));
      if (raw is Map) {
        final ok = raw['ok'] == true;
        final local = raw['localPort'];
        final n = local is int ? local : int.tryParse('$local');
        final err = raw['error'] is String ? raw['error'] as String : '';
        final relay = raw['relay'] == true;
        final path = raw['path'] is String ? raw['path'] as String : '';
        if (ok && n != null && n > 0) {
          LinkTrace.instance.vpn(
            'bridge 127.0.0.1:$n -> $host:$port peer path: ${path.isEmpty ? "?" : path}',
          );
          if (relay) {
            LinkTrace.instance.vpn(
              'bridge via DERP relay (higher latency; grill firmware allows relay MQTT)',
            );
          }
          return (port: n, error: '', relay: relay);
        }
        return (
          port: null,
          error: err.isEmpty ? 'phone tunnel bridge failed' : err,
          relay: relay,
        );
      }
    } on TimeoutException {
      return (port: null, error: 'phone tunnel bridge timed out', relay: false);
    } on PlatformException catch (e) {
      return (
        port: null,
        error: e.message ?? 'phone tunnel bridge failed',
        relay: false,
      );
    } on MissingPluginException {
      return (port: null, error: 'phone tunnel is not in this build', relay: false);
    }
    return (port: null, error: 'phone tunnel bridge failed', relay: false);
  }

  static Future<TailnetDirectProbe> _probeNativeHttp({
    required String host,
    required int port,
    required Duration timeout,
  }) async {
    try {
      final raw = await _channel
          .invokeMethod<Object?>('probeDirectHttp', {
            'host': host,
            'port': port,
            'timeoutMs': timeout.inMilliseconds,
          })
          .timeout(timeout + const Duration(seconds: 1));
      if (raw is Map) {
        final ok = raw['reachable'] == true;
        final code = raw['statusCode'];
        return TailnetDirectProbe(
          reachable: ok,
          statusCode: code is int ? code : int.tryParse('$code'),
          usedNativeChannel: true,
        );
      }
    } on PlatformException {
      // Ignore.
    } on MissingPluginException {
      // Ignore.
    }
    return const TailnetDirectProbe(reachable: false);
  }

  static Future<TailnetDirectProbe> _probeDartHttp({
    required String host,
    required int port,
    required Duration timeout,
  }) async {
    final uri = Uri.parse('http://$host:$port/');
    try {
      final response = await http.head(uri).timeout(timeout);
      return TailnetDirectProbe(
        reachable: response.statusCode > 0 && response.statusCode < 500,
        statusCode: response.statusCode,
      );
    } catch (_) {
      try {
        final response = await http.get(uri).timeout(timeout);
        return TailnetDirectProbe(
          reachable: response.statusCode > 0 && response.statusCode < 500,
          statusCode: response.statusCode,
        );
      } catch (_) {
        return const TailnetDirectProbe(reachable: false);
      }
    }
  }
}
