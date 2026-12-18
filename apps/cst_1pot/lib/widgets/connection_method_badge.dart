import 'package:flutter/material.dart';

import '../ble/grill_ble_trust.dart';
import '../cook_theme.dart';
import '../lan_host.dart';
import '../models/device_state.dart';
import '../tailnet_host.dart';
import 'cook_actuator_badges.dart';

/// How the phone is talking to the controller (primary path when connected).
enum PhoneLinkKind { none, ble, local, cloud, vpn }

/// Active cook data path (the one yellow badge). Prefers the per-link state
/// published by EsphomeLink; falls back to the legacy broker/label heuristics.
/// Yellow only after that path is actually carrying cook data.
PhoneLinkKind? homeActivePhoneLink(DeviceState s) {
  if (!s.grillDataLive) return null;
  switch (s.activePath) {
    case 'ble':
      return PhoneLinkKind.ble;
    case 'lan':
      return PhoneLinkKind.local;
    case 'vpn':
      return PhoneLinkKind.vpn;
  }
  final broker = s.mqttBrokerHost.trim();
  if (broker.isNotEmpty && s.connected) {
    if (TailnetHost.isTailnetIpv4(broker)) return PhoneLinkKind.vpn;
    if (LanHost.isIpv4(broker)) return PhoneLinkKind.local;
  }
  if (s.connected && s.linkLabel.trim() == 'Bluetooth' && broker.isEmpty) {
    return PhoneLinkKind.ble;
  }
  return null;
}

/// The footer or the link line already says the controller is not answering.
bool controllerReportsNotResponding(DeviceState s) {
  const down = 'Controller not responding';
  return s.linkLabel.trim() == down || s.statusMsg.trim() == down;
}

/// Wi-Fi rail: the controller is on an access point, or this phone has a live
/// LAN cook session with it. Hidden while Bluetooth is the cook path.
/// The phone's own Wi-Fi does not light this mark.
bool homeWifiLinkVisible(DeviceState s) {
  if (controllerReportsNotResponding(s)) return false;
  if (homeActivePhoneLink(s) == PhoneLinkKind.ble) return false;
  if (homeWifiLinkActive(s)) return true;
  return s.grillWifiStaUp == true;
}

/// Yellow only after the phone and controller have a live Wi-Fi cook session.
/// The controller having an address is not that handshake.
bool homeWifiLinkActive(DeviceState s) {
  if (controllerReportsNotResponding(s)) return false;
  if (!s.grillDataLive) return false;
  return homeActivePhoneLink(s) == PhoneLinkKind.local;
}

/// Blue BLE badge while Bluetooth is carrying cook control.
/// The controller can still be on its access point; that does not keep Wi-Fi.
bool homeBleLinkActive(DeviceState s) {
  if (!s.grillDataLive) return false;
  return homeActivePhoneLink(s) == PhoneLinkKind.ble;
}

IconData _homeLinkIconFor(PhoneLinkKind kind) {
  switch (kind) {
    case PhoneLinkKind.vpn:
      return Icons.vpn_key_outlined;
    case PhoneLinkKind.cloud:
      return Icons.cloud_outlined;
    case PhoneLinkKind.local:
      return Icons.wifi;
    case PhoneLinkKind.ble:
      return Icons.bluetooth;
    case PhoneLinkKind.none:
      return Icons.cloud_outlined;
  }
}

String _homeLinkLabelFor(PhoneLinkKind kind) {
  switch (kind) {
    case PhoneLinkKind.vpn:
      return 'VPN';
    case PhoneLinkKind.cloud:
      return 'Cloud';
    case PhoneLinkKind.local:
      return 'Wi-Fi';
    case PhoneLinkKind.ble:
      return 'BLE';
    case PhoneLinkKind.none:
      return '';
  }
}

/// Right rail rows align with Fan / Auger / Ign on the left.
/// Row 0: Cloud (portal). Row 1: VPN + BLE. Row 2: Wi-Fi.
class CookHomeActiveLinkRail extends StatelessWidget {
  const CookHomeActiveLinkRail({
    super.key,
    required this.state,
    this.portalCloudRow,
    this.demoLinks = false,
  });

  final DeviceState state;

  /// Demo cook: Cloud, Wi-Fi, and BLE all show as on together.
  final bool demoLinks;

  /// Fan row on the right when portal is enabled.
  final Widget? portalCloudRow;

  static const activeYellow = Color(0xFFEAB308);
  static const bleBlue = Color(0xFF3B82F6);

  /// Upper-right CONNECTED badge on Control (also used for tab title name).
  static TextStyle badgeTextStyle(Color color) => TextStyle(
        color: color,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        height: 1.1,
        letterSpacing: 0.4,
      );

  @override
  Widget build(BuildContext context) {
    final active = homeActivePhoneLink(state);
    final vpnUp = state.vpnLinkUp || state.phoneTunnelUp;
    final showVpn = vpnUp || active == PhoneLinkKind.vpn;
    final wifiVisible = demoLinks || homeWifiLinkVisible(state);
    final wifiActive = demoLinks || homeWifiLinkActive(state);
    final blePairingReady = state.grillBlePairingReady ||
        (GrillBleTrust.isPairingReadyLine(state.statusMsg) &&
            state.grillBlePaired != true);
    final bleUnpairedAttention = GrillBleTrust.isUnpairedLine(state.statusMsg) &&
        !blePairingReady &&
        state.grillBlePaired != true;
    final wifiUp = state.grillWifiStaUp == true;
    final bleActive = demoLinks || homeBleLinkActive(state);
    final bleVisible = bleActive ||
        (!wifiUp && (state.bleLinkUp || blePairingReady || bleUnpairedAttention));
    final blePending = !bleActive && !wifiUp && bleUnpairedAttention;
    final bleHighlight = bleActive || (!wifiUp && blePairingReady);

    Widget? fanRow = portalCloudRow;

    Widget? augerRow;
    if (showVpn || bleVisible) {
      augerRow = _CookHomeMiddleLinkRow(
        vpn: showVpn
            ? PhoneLinkBadge(
                icon: _homeLinkIconFor(PhoneLinkKind.vpn),
                label: _homeLinkLabelFor(PhoneLinkKind.vpn),
                active: active == PhoneLinkKind.vpn,
                activeColor: activeYellow,
              )
            : null,
        ble: bleVisible
            ? PhoneLinkBadge(
                icon: Icons.bluetooth,
                label: 'BLE',
                active: bleActive || bleHighlight || blePending,
                activeColor: bleBlue,
              )
            : null,
      );
    }

    Widget? ignRow;
    if (wifiVisible) {
      ignRow = PhoneLinkBadge(
        icon: Icons.wifi,
        label: 'Wi-Fi',
        active: wifiActive,
        activeColor: CookTheme.chamberYellow,
      );
    }

    return SizedBox(
      width: kCookHomeSideRailWidth,
      child: cookHomeRailColumn([fanRow, augerRow, ignRow]),
    );
  }

}

/// Auger row: VPN and BLE share the middle slot (side by side when both up).
class _CookHomeMiddleLinkRow extends StatelessWidget {
  const _CookHomeMiddleLinkRow({this.vpn, this.ble});

  final Widget? vpn;
  final Widget? ble;

  @override
  Widget build(BuildContext context) {
    if (vpn != null && ble != null) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Center(child: vpn)),
          const SizedBox(width: 2),
          Expanded(child: Center(child: ble)),
        ],
      );
    }
    return Center(child: vpn ?? ble);
  }
}

/// Home cook screen: BLE (setup) on top, Local LAN session underneath.
class PhoneConnectionBadges extends StatelessWidget {
  const PhoneConnectionBadges({super.key, required this.localActive});

  /// True when this phone has a live controller MQTT session on home Wi-Fi.
  final bool localActive;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: kCookHomeSideRailWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _badgeGlyph(Icons.bluetooth, 'BLE', active: false),
          const SizedBox(height: 8),
          _badgeGlyph(Icons.bolt, 'Local', active: localActive),
        ],
      ),
    );
  }

  Widget _badgeGlyph(IconData icon, String label, {required bool active}) {
    final color = active ? CookTheme.controlAccent : CookTheme.muted;
    return SizedBox(
      width: 44,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

/// Single home-screen connection badge ('Remote' top centre, 'Local' right
/// of the chamber temperature). Dimmed when [active] is false.
class PhoneLinkBadge extends StatelessWidget {
  const PhoneLinkBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    this.activeColor,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color? activeColor;

  @override
  Widget build(BuildContext context) {
    final accent = activeColor ?? CookTheme.controlAccent;
    final color = active ? accent : CookTheme.muted;
    return SizedBox(
      width: kCookHomeSideRailWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, color: color, size: 22),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class ConnectionLinkIcons extends StatelessWidget {
  const ConnectionLinkIcons({
    super.key,
    required this.cloudActive,
    required this.localActive,
    required this.bleActive,
    this.showLanRow = true,
    this.showHa = false,
    this.haActive = false,
  });

  final bool cloudActive;
  final bool localActive;
  final bool bleActive;
  final bool showLanRow;

  /// Legacy HA row; hidden unless explicitly enabled and configured.
  final bool showHa;
  final bool haActive;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _glyph(Icons.cloud_outlined, 'Cloud', cloudActive),
        if (showHa) ...[const SizedBox(height: 8), _haMark(haActive)],
        if (showLanRow) ...[
          const SizedBox(height: 8),
          _glyph(Icons.bolt, 'Local', localActive),
        ],
        const SizedBox(height: 8),
        _glyph(Icons.bluetooth, 'BLE', bleActive),
      ],
    );
  }

  Widget _glyph(IconData icon, String? label, bool active) {
    final color = active ? CookTheme.controlAccent : CookTheme.muted;
    return SizedBox(
      width: 44,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 24),
          if (label != null) ...[
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
                height: 1.0,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _haMark(bool active) {
    final color = active ? CookTheme.controlAccent : CookTheme.muted;
    return SizedBox(
      width: 44,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 30,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: color, width: 1.5),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              'HA',
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                height: 1.0,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Single-badge helper (settings / compact rows).
class ConnectionMethodBadge extends StatelessWidget {
  const ConnectionMethodBadge({super.key, required this.kind});

  final PhoneLinkKind kind;

  @override
  Widget build(BuildContext context) {
    final active = kind != PhoneLinkKind.none;
    final color = active ? CookTheme.controlAccent : CookTheme.muted;
    final IconData icon;
    final String label;
    switch (kind) {
      case PhoneLinkKind.ble:
        icon = Icons.bluetooth;
        label = 'BLE';
      case PhoneLinkKind.cloud:
        icon = Icons.cloud_outlined;
        label = 'Remote';
      case PhoneLinkKind.local:
        icon = Icons.wifi;
        label = 'Wi-Fi';
      case PhoneLinkKind.vpn:
        icon = Icons.vpn_key_outlined;
        label = 'VPN';
      case PhoneLinkKind.none:
        icon = Icons.wifi;
        label = 'Wi-Fi';
    }
    return SizedBox(
      width: 52,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
