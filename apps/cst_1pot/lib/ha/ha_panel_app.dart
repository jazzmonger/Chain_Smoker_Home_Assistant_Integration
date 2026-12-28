import 'dart:async';

import 'package:flutter/material.dart';
import 'package:meta/meta.dart';

import '../active_controller_scope.dart';
import '../controller_profile.dart';
import '../controller_registry.dart';
import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../demo/panel_demo_prefs.dart';
import '../esphome_link.dart';
import 'ha_grill_list_row.dart';
import '../home_assistant_link.dart';
import '../phone_app_theme.dart';
import '../screens/ha_grill_picker.dart';
import '../screens/shell_screen.dart';
import 'ha_entry_route.dart';
import 'ha_frontend_bridge.dart';

/// Home Assistant iframe: one [ShellScreen] on the HA cook transport.
class HaPanelApp extends StatefulWidget {
  const HaPanelApp({
    super.key,
    @visibleForTesting this.grillListForTest,
    @visibleForTesting this.startHaPanelForTest,
    @visibleForTesting this.removeGrillForTest,
  });

  @visibleForTesting
  final Future<List<HaGrillListRow>> Function()? grillListForTest;

  @visibleForTesting
  final Future<void> Function(String entryId)? startHaPanelForTest;

  @visibleForTesting
  final Future<void> Function(String entryId)? removeGrillForTest;

  @override
  State<HaPanelApp> createState() => _HaPanelAppState();
}

class _HaPanelAppState extends State<HaPanelApp> {
  final _navKey = GlobalKey<NavigatorState>();
  final _link = EsphomeLink();
  final _demo = DemoCook();
  final _homeAssistant = HomeAssistantLink();
  final Map<String, String> _entryByDeviceId = {};
  String? _error;
  var _ready = false;
  var _initialTab = 0;
  String? _activeEntryId;
  Timer? _entryRouteTimer;

  @override
  void initState() {
    super.initState();
    _link.bindDemoCook(_demo);
    _demo.addListener(_onDemoModeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_boot()));
  }

  void _onDemoModeChanged() {
    if (!mounted) return;
    _link.setDemoPaused(_demo.running);
    unawaited(PanelDemoPrefs.saveEnabled(_demo.running));
    setState(() {});
  }

  Future<void> _restoreDemoIfSaved() async {
    if (!await PanelDemoPrefs.loadEnabled()) return;
    if (!mounted) return;
    _demo.start(setpointF: _link.state.value.setpointF, mirror: _link.state.value);
    _link.setDemoPaused(true);
  }

  Future<List<HaGrillListRow>> _fetchGrillList() {
    final override = widget.grillListForTest;
    if (override != null) return override();
    return _link.listGrills();
  }

  Future<void> _removeGrill(String entryId) async {
    final override = widget.removeGrillForTest;
    if (override != null) {
      await override(entryId);
    } else {
      await _link.removeGrill(entryId);
    }
    String? deviceId;
    _entryByDeviceId.removeWhere((id, mapped) {
      if (mapped != entryId) return false;
      deviceId = id;
      return true;
    });
    final removedId = deviceId;
    if (removedId != null && removedId.isNotEmpty) {
      await ControllerRegistry.instance.removeProfile(removedId);
    }
    if (_activeEntryId == entryId) {
      _activeEntryId = null;
    }
  }

  Future<void> _startHaPanel(String entryId) async {
    final override = widget.startHaPanelForTest;
    if (override != null) {
      await override(entryId);
      _activeEntryId = entryId;
      return;
    }
    await _link.startHaPanel(entryId: entryId);
    _activeEntryId = entryId;
  }

  String? _entryIdFromRoute() => HaEntryRoute.resolve(
        Uri.base,
        HaFrontendBridge.entryIdFromParentSearch(),
      );

  Future<void> _applyEntryFromRoute() async {
    final id = _entryIdFromRoute();
    if (id == null || id.isEmpty) return;
    if (id == _activeEntryId) return;
    try {
      await _startHaPanel(id);
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  void _startEntryRouteWatch() {
    _entryRouteTimer?.cancel();
    _entryRouteTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_applyEntryFromRoute()),
    );
  }

  Future<void> _syncGrillRegistry(List<HaGrillListRow> grills) async {
    _entryByDeviceId.clear();
    final keep = <String>[];
    for (final g in grills) {
      final deviceId = g.deviceId.trim().isNotEmpty ? g.deviceId.trim() : g.entryId;
      _entryByDeviceId[deviceId] = g.entryId;
      keep.add(deviceId);
      await ControllerRegistry.instance.upsertProfile(
        ControllerProfile(
          deviceId: deviceId,
          displayName: g.displayName,
          lanHost: '$deviceId.local',
        ),
      );
    }
    // Browser storage can still hold phone or portal controllers from an
    // earlier session. The HA panel only keeps grills from list_grills.
    await ControllerRegistry.instance.retainHaProfiles(keep);
  }

  Future<void> _pickGrill() async {
    final grills = await _fetchGrillList();
    if (!mounted || grills.isEmpty) return;
    await _syncGrillRegistry(grills);
    if (grills.length == 1) {
      await _startHaPanel(grills.first.entryId);
      return;
    }
    final nav = _navKey.currentState;
    if (nav == null) {
      throw StateError('Panel navigator not ready.');
    }
    final picked = await nav.push<String>(
      MaterialPageRoute(
        builder: (_) => HaGrillPickerScreen(
          grills: [
            for (final g in grills)
              HaGrillRow(
                entryId: g.entryId,
                displayName: g.displayName,
                connected: g.connected,
                loaded: g.loaded,
                canDelete: g.canRemove,
              ),
          ],
          canDelete: grills.every((g) => g.canRemove),
          onPick: (id) => nav.pop(id),
          onDelete: _removeGrill,
        ),
      ),
    );
    if (picked == null || picked.isEmpty) {
      throw StateError('No controller selected.');
    }
    await _startHaPanel(picked);
  }

  Future<void> _boot() async {
    try {
      await PhoneAppTheme.instance.load();
    } catch (_) {}
    await ControllerRegistry.instance.ensureLoaded();
    try {
      _initialTab = Uri.base.queryParameters['view'] == 'tuning' ? 4 : 0;
      final fromRoute = _entryIdFromRoute();
      if (fromRoute != null) {
        final grills = await _fetchGrillList();
        await _syncGrillRegistry(grills);
        await _startHaPanel(fromRoute);
      } else {
        final grills = await _fetchGrillList();
        await _syncGrillRegistry(grills);
        if (grills.isEmpty) {
          throw StateError(
            'No Chain Smoker controllers in Home Assistant. Add the integration first.',
          );
        }
        if (grills.length == 1) {
          await _startHaPanel(grills.first.entryId);
        } else if (!mounted) {
          return;
        } else {
          await _pickGrill();
        }
      }
      final haOrigin = Uri.base.origin;
      if (haOrigin.isNotEmpty) {
        await _homeAssistant.saveBaseUrl(haOrigin);
      }
      await _restoreDemoIfSaved();
      if (!mounted) return;
      _startEntryRouteWatch();
      setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      final detail = _link.lastConnectFailureDetail;
      setState(() {
        _error = detail != null && detail.isNotEmpty && !e.toString().contains(detail)
            ? '${e.toString()}\n\n$detail'
            : e.toString();
      });
    }
  }

  Future<void> _switchGrillByDeviceId(String deviceId) async {
    final id = deviceId.trim();
    if (id.isEmpty) return;
    var entryId = _entryByDeviceId[id];
    if (entryId == null) {
      final grills = await _fetchGrillList();
      await _syncGrillRegistry(grills);
      entryId = _entryByDeviceId[id];
    }
    await _startHaPanel(entryId ?? id);
    await ControllerRegistry.instance.setActive(id);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _entryRouteTimer?.cancel();
    _demo.removeListener(_onDemoModeChanged);
    unawaited(_link.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ActiveControllerScope(
      registry: ControllerRegistry.instance,
      child: MaterialApp(
        navigatorKey: _navKey,
        title: 'Chain Smoker',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: 'Roboto',
          scaffoldBackgroundColor: CookTheme.bgTop,
        ),
        home: _error != null
            ? _ErrorScaffold(message: _error!)
            : !_ready
                ? const Scaffold(
                    backgroundColor: Color(0xFF080A0C),
                    body: Center(child: CircularProgressIndicator()),
                  )
                : ShellScreen(
                    link: _link,
                    demo: _demo,
                    homeAssistant: _homeAssistant,
                    initialTab: _initialTab,
                    onReprovision: () {},
                    onPairAgain: () {},
                    onFactoryResetComplete: () async {},
                    onConfigureWifi: () {},
                    onReconfigure: () {},
                    onAutoReconnect: () async {},
                    onSwitchController: _switchGrillByDeviceId,
                    onAddController: () {},
                    onPairController: _switchGrillByDeviceId,
                    onRemoveController: (_, {required bool portalUnlink}) async =>
                        false,
                  ),
      ),
    );
  }
}

class _ErrorScaffold extends StatelessWidget {
  const _ErrorScaffold({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF080A0C),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            message,
            style: const TextStyle(color: Color(0xFFF4F4F5), fontSize: 14),
          ),
        ),
      ),
    );
  }
}