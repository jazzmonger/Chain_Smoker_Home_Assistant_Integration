import 'package:flutter/material.dart';

import '../../about_diagnostics.dart';
import '../../controller_registry.dart';
import '../../esphome_link.dart';

/// Active controller label for every Settings drill-down screen.
class SettingsControllerScope extends StatefulWidget {
  const SettingsControllerScope({
    super.key,
    required this.link,
    required this.child,
  });

  final EsphomeLink link;
  final Widget child;

  static ({String name, String deviceId})? dataOf(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<_SettingsControllerData>();
    return scope?.data;
  }

  @override
  State<SettingsControllerScope> createState() => _SettingsControllerScopeState();
}

class _SettingsControllerScopeState extends State<SettingsControllerScope> {
  @override
  void initState() {
    super.initState();
    widget.link.state.addListener(_markNeedsBuild);
    ControllerRegistry.instance.addListener(_markNeedsBuild);
  }

  @override
  void dispose() {
    widget.link.state.removeListener(_markNeedsBuild);
    ControllerRegistry.instance.removeListener(_markNeedsBuild);
    super.dispose();
  }

  void _markNeedsBuild() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.link.state.value;
    final profile = ControllerRegistry.instance.activeProfile;
    final name = AboutDiagnostics.controllerDisplayName(
      s,
      profileName: profile?.displayName,
    );
    final deviceId = ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
    return _SettingsControllerData(
      data: (name: name, deviceId: deviceId),
      child: widget.child,
    );
  }
}

class _SettingsControllerData extends InheritedWidget {
  const _SettingsControllerData({
    required this.data,
    required super.child,
  });

  final ({String name, String deviceId}) data;

  @override
  bool updateShouldNotify(_SettingsControllerData oldWidget) {
    return oldWidget.data.name != data.name ||
        oldWidget.data.deviceId != data.deviceId;
  }
}
