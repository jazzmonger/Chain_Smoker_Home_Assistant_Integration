import 'dart:async';

import 'package:flutter/material.dart';

import '../active_controller_scope.dart';
import '../controller_catalog.dart';
import '../controller_identity.dart';
import '../controller_lan_display_name.dart';
import '../controller_profile.dart';
import '../controller_registry.dart';
import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../lan_host.dart';
import '../widgets/cook_chamber_graph.dart';
import 'connection_method_badge.dart';

/// Control tab header: pick active controller or add another.
class HomeControllerPicker extends StatefulWidget {
  const HomeControllerPicker({
    super.key,
    required this.link,
    required this.demo,
    required this.onSelectController,
    required this.onAddController,
    required this.onPairController,
    this.onManageControllers,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final Future<void> Function(String deviceId) onSelectController;
  final VoidCallback onAddController;
  final Future<void> Function(String deviceId) onPairController;
  final VoidCallback? onManageControllers;

  @override
  State<HomeControllerPicker> createState() => _HomeControllerPickerState();
}

class _HomeControllerPickerState extends State<HomeControllerPicker> {
  List<ControllerCatalogEntry> _entries = [];
  ControllerRegistry? _registry;
  bool _refreshing = false;
  bool _refreshAgain = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reg = ActiveControllerScope.of(context);
    if (!identical(reg, _registry)) {
      _registry?.removeListener(_onRegistry);
      _registry = reg;
      _registry!.addListener(_onRegistry);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.link.state.addListener(_onLinkState);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.link.state.removeListener(_onLinkState);
    _registry?.removeListener(_onRegistry);
    super.dispose();
  }

  void _onLinkState() {
    if (!mounted) return;
    setState(() {});
  }

  void _onRegistry() {
    if (mounted) unawaited(_refresh());
  }

  Future<void> _refresh({bool forcePortalFetch = false}) async {
    if (_refreshing) {
      _refreshAgain = forcePortalFetch || _refreshAgain;
      return;
    }
    _refreshing = true;
    try {
      do {
        final force = _refreshAgain ? true : forcePortalFetch;
        _refreshAgain = false;
        final cp = widget.link.commandPath.value;
        final activeId = _registry?.activeDeviceId;
        await ControllerLanDisplayName.refreshFromLanMqtt(
          activeBrokerIp: ControllerRegistry.instance.liveLanBrokerIp,
          activeDeviceId: activeId,
          activeLiveDisplayName: widget.link.liveSmokerDisplayName,
          activeLiveDeviceId: widget.link.liveMqttDeviceId,
        );
        final entries = await ControllerCatalog.loadMerged(
          forcePortalFetch: force,
          lanCookLive: widget.link.lanCookPathLive,
          useBleForLocal: cp.useBleForLocal,
          bleCookLive: widget.link.bleLinkUp,
        );
        if (!mounted) return;
        setState(() {
          _entries = entries;
        });
      } while (_refreshAgain && mounted);
    } finally {
      _refreshing = false;
    }
  }

  List<ControllerCatalogEntry> _entriesFromRegistry() {
    final profiles = _registry?.profiles ?? ControllerRegistry.instance.profiles;
    return [
      for (final p in profiles)
        ControllerCatalogEntry(
          deviceId: p.deviceId,
          label: p.label,
          localProvisioned: p.phoneCanUseLocally(),
          profile: p,
        ),
    ];
  }

  String _menuLabel(ControllerCatalogEntry e, String? activeId) {
    // The live name belongs to the unit that sent it, which is not always the
    // selected row (a switch in progress, or another unit on that address).
    if (LanHost.deviceIdsMatch(e.deviceId, activeId) &&
        LanHost.deviceIdsMatch(e.deviceId, widget.link.liveMqttDeviceId)) {
      final mqtt = widget.link.liveSmokerDisplayName.trim();
      if (mqtt.isNotEmpty && !LanHost.isHardwareIdLabel(mqtt, e.deviceId)) {
        return mqtt;
      }
    }
    final fromProfile = e.profile?.displayName?.trim();
    if (fromProfile != null &&
        fromProfile.isNotEmpty &&
        !LanHost.isHardwareIdLabel(fromProfile, e.deviceId)) {
      return fromProfile;
    }
    final catalog = e.label.trim();
    if (catalog.isNotEmpty &&
        !LanHost.isHardwareIdLabel(catalog, e.deviceId)) {
      return catalog;
    }
    // Active link state is one global string; never use it for other device ids.
    if (LanHost.deviceIdsMatch(e.deviceId, activeId)) {
      final live = widget.link.state.value.smokerDisplayName.trim();
      if (live.isNotEmpty && !LanHost.isHardwareIdLabel(live, e.deviceId)) {
        return live;
      }
    }
    return e.label;
  }

  bool get _multiController =>
      widget.demo.running || _entries.length > 1;

  List<ControllerCatalogEntry> _menuEntries() {
    if (!widget.demo.running) return _entries;
    return [
      for (var i = 0; i < DemoCook.controllerNames.length; i++)
        ControllerCatalogEntry(
          deviceId: DemoCook.demoDeviceIds[i],
          label: DemoCook.controllerNames[i],
          localProvisioned: true,
          portalOnline: true,
        ),
    ];
  }

  String _c5HostFor({
    required String? deviceId,
    ControllerProfile? profile,
    bool useLiveLan = false,
  }) {
    if (deviceId == null || deviceId.isEmpty) return 'Controller';
    return ControllerIdentity.fullC5LanHostname(
      deviceId: deviceId,
      profileLanHost: profile?.lanHost,
      liveLanHostname: useLiveLan
          ? widget.link.state.value.lanHostname
          : null,
    );
  }

  String _headerLabel(ControllerProfile? profile, String? activeId) {
    if (widget.demo.running) return widget.demo.controllerName;
    final live = widget.link.state.value.smokerDisplayName.trim();
    // Only when the unit that sent the name is the selected one.
    if (live.isNotEmpty &&
        LanHost.deviceIdsMatch(activeId, widget.link.liveMqttDeviceId) &&
        !LanHost.isHardwareIdLabel(live, activeId)) {
      return live;
    }
    for (final e in _entries) {
      if (!LanHost.deviceIdsMatch(e.deviceId, activeId)) continue;
      if (!LanHost.isHardwareIdLabel(e.label, e.deviceId)) return e.label;
    }
    final n = profile?.displayName?.trim() ?? '';
    if (n.isNotEmpty && !LanHost.isHardwareIdLabel(n, profile?.deviceId)) {
      return n;
    }
    final fromRegistry = _entriesFromRegistry();
    for (final e in fromRegistry) {
      if (!LanHost.deviceIdsMatch(e.deviceId, activeId)) continue;
      if (!LanHost.isHardwareIdLabel(e.label, e.deviceId)) return e.label;
    }
    return _c5HostFor(deviceId: activeId, profile: profile, useLiveLan: true);
  }

  /// Friendly name first so the picker reads as choosing Bench1 / Jeff's Traeger.
  String _primaryPickerLabel(ControllerCatalogEntry e, String? activeId) {
    return _menuLabel(e, activeId);
  }

  bool _phoneLiveForActive(String? activeId) {
    if (activeId == null || activeId.isEmpty) return false;
    if (widget.demo.running) return true;
    return widget.link.state.value.connected;
  }

  Future<void> _openMenu() async {
    if (!widget.demo.running && _entries.isEmpty) {
      _entries = _entriesFromRegistry();
    }
    if (!mounted) return;
    final menuEntries = _menuEntries();
    unawaited(_refresh(forcePortalFetch: true));
    final registry = ActiveControllerScope.of(context);
    final activeId = registry.activeDeviceId;
    final phoneLive = _phoneLiveForActive(activeId);
    final box = context.findRenderObject() as RenderBox?;
    final offset = box?.localToGlobal(Offset.zero) ?? Offset.zero;
    final size = box?.size ?? Size.zero;

    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        offset.dx,
        offset.dy + size.height,
        offset.dx + size.width,
        offset.dy + size.height + 8,
      ),
      items: [
        for (final e in menuEntries)
          PopupMenuItem<String>(
            value: e.deviceId,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _primaryPickerLabel(e, activeId),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  _subtitle(
                    e,
                    activeId: activeId,
                    phoneLive: phoneLive,
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: CookTheme.muted,
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        if (widget.onManageControllers != null)
          const PopupMenuItem<String>(
            value: '__manage__',
            child: Text('Manage controllers...'),
          ),
        if (widget.onManageControllers != null) const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '__add__',
          child: Text('Add New Controller'),
        ),
      ],
    );

    if (!mounted || selected == null) return;
    if (widget.demo.running && DemoCook.demoDeviceIds.contains(selected)) {
      widget.demo.selectDemoController(selected);
      return;
    }
    if (selected == '__manage__') {
      widget.onManageControllers?.call();
      return;
    }
    if (selected == '__add__') {
      widget.onAddController();
      return;
    }
    final entry = _entries.firstWhere(
      (e) => e.deviceId == selected,
      orElse: () => ControllerCatalogEntry(
        deviceId: selected,
        label: selected,
        localProvisioned: false,
      ),
    );
    if (!entry.localProvisioned) {
      await widget.onPairController(selected);
      return;
    }
    if (!LanHost.deviceIdsMatch(selected, activeId)) {
      await widget.onSelectController(selected);
    }
  }

  String _deviceIdHint(String deviceId) {
    final suffix = LanHost.grillMacSuffix5(deviceId);
    if (suffix != null && suffix.isNotEmpty) return suffix;
    final norm = LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim();
    return LanHost.stripLocalSuffix(norm);
  }

  String _subtitle(
    ControllerCatalogEntry e, {
    required String? activeId,
    required bool phoneLive,
  }) {
    // One host line only: "Online · cst1pot-….local" (not a separate host row).
    final host = _multiController
        ? _c5HostFor(
            deviceId: e.deviceId,
            profile: e.profile,
            useLiveLan: LanHost.deviceIdsMatch(e.deviceId, activeId),
          )
        : _deviceIdHint(e.deviceId);
    if (widget.demo.running) return 'Online';
    final active =
        activeId != null && LanHost.deviceIdsMatch(e.deviceId, activeId);
    final s = widget.link.state.value;
    String status;
    if (active) {
      if (phoneLive && s.grillDataLive) {
        status = 'Online';
      } else if (phoneLive) {
        status = 'Syncing';
      } else {
        status = 'Not connected';
      }
    } else if (!e.localProvisioned) {
      status = 'Needs pairing on this phone';
    } else {
      final lan = _registry?.lanReachableOnline(e.deviceId);
      if (lan == true) {
        status = 'Online';
      } else if (lan == false) {
        status = 'Offline';
      } else if (e.portalOnline == true) {
        status = 'Online';
      } else if (e.portalOnline == false) {
        status = 'Offline';
      } else {
        status = 'Checking…';
      }
    }
    if (host.isEmpty || host == 'Controller') return status;
    return '$status · $host';
  }

  bool _activeEntryLocallyOk(String? activeId) {
    if (activeId == null || activeId.isEmpty) return false;
    for (final e in _entries) {
      if (LanHost.deviceIdsMatch(e.deviceId, activeId)) {
        return e.localProvisioned;
      }
    }
    final p = _registry?.activeProfile;
    if (p != null && LanHost.deviceIdsMatch(p.deviceId, activeId)) {
      return p.phoneCanUseLocally();
    }
    return false;
  }

  bool _selectedSmokerLinkValid() {
    if (widget.demo.running) return true;
    final s = widget.link.state.value;
    if (!s.connected || !s.grillDataLive) return false;
    if (widget.link.viewOnly) return true;
    return widget.link.cookPathLive;
  }

  @override
  Widget build(BuildContext context) {
    final registry = ActiveControllerScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        registry,
        widget.demo.running ? widget.demo : widget.link.state,
      ]),
      builder: (context, _) {
        final profile = registry.activeProfile;
        final activeId = registry.activeDeviceId;
        final label = _headerLabel(profile, activeId);

        final cloudLive = widget.link.viewOnly &&
            widget.link.state.value.connected &&
            widget.link.state.value.grillDataLive;
        final showConnected = cloudLive ||
            (_selectedSmokerLinkValid() &&
                _activeEntryLocallyOk(activeId) &&
                !widget.link.controllerIdentityMismatch &&
                widget.link.homeLanTelemetryReady &&
                widget.link.grillMqttLive &&
                widget.link.state.value.grillDataLive &&
                !widget.link.state.value.linkLabel
                    .trim()
                    .startsWith('Wi-Fi reconnect'));

        // No Wi-Fi, Bluetooth, or VPN path: telemetry from the VPS, no commands.
        final cloudView = !widget.demo.running &&
            widget.link.state.value.cloudViewLive;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openMenu,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.only(left: 4, right: 4, top: 2, bottom: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CookChamberGraphTitleStyle.text(color: CookTheme.fg),
                ),
              ),
              Icon(
                Icons.arrow_drop_down,
                color: CookTheme.fg,
                size: 22,
              ),
            ],
          ),
        ),
      ),
              ),
            ),
            if (showConnected || cloudView) ...[
              const SizedBox(width: 8),
              Text(
                showConnected ? 'CONNECTED' : 'CLOUD',
                style: CookHomeActiveLinkRail.badgeTextStyle(
                  CookHomeActiveLinkRail.activeYellow,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
