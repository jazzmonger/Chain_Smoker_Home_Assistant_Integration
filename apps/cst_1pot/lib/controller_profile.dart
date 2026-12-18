import 'dart:convert';

import 'lan_host.dart';

/// One Chain Smoker 1-Pot unit provisioned on this phone.
class ControllerProfile {
  const ControllerProfile({
    required this.deviceId,
    this.displayName,
    this.lanHost,
    this.bleVerified = false,
    this.manualLanIp,
    this.tailnetHost,
    this.mqttBroker,
    this.mqttPort,
    this.mqttUser,
    this.mqttId,
    this.discoveredLanIp,
    this.needsPairing = false,
    this.localNotifyOnly = false,
  });

  final String deviceId;
  final String? displayName;
  final String? lanHost;
  final bool bleVerified;
  final String? manualLanIp;
  final String? tailnetHost;
  final String? mqttBroker;
  final int? mqttPort;
  final String? mqttUser;
  final String? mqttId;
  /// Last LAN IPv4 seen for this unit (not shared with other controllers).
  final String? discoveredLanIp;
  final bool needsPairing;

  /// Joined by QR. Cook banners stay local. No Apple or Google backup
  /// for this controller on this phone.
  final bool localNotifyOnly;

  String get label {
    final n = displayName?.trim();
    if (n != null &&
        n.isNotEmpty &&
        !LanHost.isHardwareIdLabel(n, deviceId)) {
      return n;
    }
    return 'Controller';
  }

  /// Phone has enough saved state to reach this unit on the LAN (not only BLE pair).
  bool phoneCanUseLocally({String? verifiedLanIp}) {
    if (needsPairing) return false;
    if (bleVerified) return true;
    final verified = verifiedLanIp?.trim() ?? '';
    if (verified.isNotEmpty) return true;
    if (mqttUser != null && mqttUser!.trim().isNotEmpty) return true;
    final ip = discoveredLanIp ?? manualLanIp;
    if (ip != null && ip.trim().isNotEmpty) return true;
    final host = lanHost?.trim() ?? '';
    return host.isNotEmpty;
  }

  ControllerProfile copyWith({
    String? deviceId,
    String? displayName,
    String? lanHost,
    bool? bleVerified,
    String? manualLanIp,
    String? tailnetHost,
    String? mqttBroker,
    int? mqttPort,
    String? mqttUser,
    String? mqttId,
    String? discoveredLanIp,
    bool? needsPairing,
    bool? localNotifyOnly,
    bool clearDiscoveredLanIp = false,
    bool clearDisplayName = false,
    bool clearLanHost = false,
    bool clearManualLanIp = false,
    bool clearTailnetHost = false,
  }) {
    return ControllerProfile(
      deviceId: deviceId ?? this.deviceId,
      displayName: clearDisplayName ? null : (displayName ?? this.displayName),
      lanHost: clearLanHost ? null : (lanHost ?? this.lanHost),
      bleVerified: bleVerified ?? this.bleVerified,
      manualLanIp:
          clearManualLanIp ? null : (manualLanIp ?? this.manualLanIp),
      tailnetHost:
          clearTailnetHost ? null : (tailnetHost ?? this.tailnetHost),
      mqttBroker: mqttBroker ?? this.mqttBroker,
      mqttPort: mqttPort ?? this.mqttPort,
      mqttUser: mqttUser ?? this.mqttUser,
      mqttId: mqttId ?? this.mqttId,
      discoveredLanIp: clearDiscoveredLanIp
          ? null
          : (discoveredLanIp ?? this.discoveredLanIp),
      needsPairing: needsPairing ?? this.needsPairing,
      localNotifyOnly: localNotifyOnly ?? this.localNotifyOnly,
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        if (displayName != null && displayName!.isNotEmpty)
          'displayName': displayName,
        if (lanHost != null && lanHost!.isNotEmpty) 'lanHost': lanHost,
        'bleVerified': bleVerified,
        if (manualLanIp != null && manualLanIp!.isNotEmpty)
          'manualLanIp': manualLanIp,
        if (tailnetHost != null && tailnetHost!.isNotEmpty)
          'tailnetHost': tailnetHost,
        if (mqttBroker != null && mqttBroker!.isNotEmpty)
          'mqttBroker': mqttBroker,
        if (mqttPort != null) 'mqttPort': mqttPort,
        if (mqttUser != null && mqttUser!.isNotEmpty) 'mqttUser': mqttUser,
        if (mqttId != null && mqttId!.isNotEmpty) 'mqttId': mqttId,
        if (discoveredLanIp != null && discoveredLanIp!.isNotEmpty)
          'discoveredLanIp': discoveredLanIp,
        if (needsPairing) 'needsPairing': true,
        if (localNotifyOnly) 'localNotifyOnly': true,
      };

  static ControllerProfile? fromJson(Map<String, dynamic> json) {
    final id = json['deviceId']?.toString().trim() ?? '';
    if (id.isEmpty) return null;
    return ControllerProfile(
      deviceId: id,
      displayName: json['displayName']?.toString(),
      lanHost: json['lanHost']?.toString(),
      bleVerified: json['bleVerified'] == true,
      manualLanIp: json['manualLanIp']?.toString(),
      tailnetHost: json['tailnetHost']?.toString(),
      mqttBroker: json['mqttBroker']?.toString(),
      mqttPort: json['mqttPort'] is int
          ? json['mqttPort'] as int
          : int.tryParse('${json['mqttPort']}'),
      mqttUser: json['mqttUser']?.toString(),
      mqttId: json['mqttId']?.toString(),
      discoveredLanIp: json['discoveredLanIp']?.toString(),
      needsPairing: json['needsPairing'] == true,
      localNotifyOnly: json['localNotifyOnly'] == true,
    );
  }

  static List<ControllerProfile> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final out = <ControllerProfile>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final p = fromJson(item);
          if (p != null) out.add(p);
        } else if (item is Map) {
          final p = fromJson(Map<String, dynamic>.from(item));
          if (p != null) out.add(p);
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  static String encodeList(List<ControllerProfile> profiles) {
    return jsonEncode(profiles.map((p) => p.toJson()).toList());
  }
}
