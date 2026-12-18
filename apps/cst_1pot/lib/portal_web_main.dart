import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'active_controller_scope.dart';
import 'controller_profile.dart';
import 'controller_registry.dart';
import 'cook_theme.dart';
import 'demo/demo_cook.dart';
import 'esphome_link.dart';
import 'phone_app_theme.dart';
import 'portal_api.dart';
import 'portal_web_shell.dart';

/// Browser live view for the consumer portal (`/1pot/live/index.html?device=…`).
/// Session cookie auth. Control, Temps, and Recipes. Settings stays inactive.
/// Cook commands stay off.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PortalApi.browserCookieSession = true;
  runApp(const PortalWebApp());
}

class PortalWebApp extends StatefulWidget {
  const PortalWebApp({super.key});

  @override
  State<PortalWebApp> createState() => _PortalWebAppState();
}

class _PortalWebAppState extends State<PortalWebApp> {
  final _link = EsphomeLink();
  final _demo = DemoCook();
  String? _error;
  var _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_boot()));
  }

  Future<void> _boot() async {
    try {
      await PhoneAppTheme.instance.load();
    } catch (_) {}
    final deviceId = Uri.base.queryParameters['device']?.trim() ?? '';
    if (deviceId.isEmpty) {
      setState(() {
        _error = 'Missing controller. Open Live from your portal controller list.';
      });
      return;
    }
    try {
      await _link.startPortalWebLive(deviceId: deviceId);
      await _seedController(deviceId);
      if (!mounted) return;
      setState(() => _started = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not connect live feed: $e');
    }
  }

  Future<void> _seedController(String deviceId) async {
    var name = '';
    try {
      final devices = await PortalApi().fetchMyDevices();
      for (final d in devices) {
        if (d.deviceId.trim().toLowerCase() == deviceId.trim().toLowerCase()) {
          name = d.label.trim();
          break;
        }
      }
    } catch (_) {}
    if (name == deviceId) name = '';
    final registry = ControllerRegistry.instance;
    await registry.upsertProfile(
      ControllerProfile(
        deviceId: deviceId,
        displayName: name.isEmpty ? null : name,
        lanHost: deviceId,
      ),
    );
    await registry.setActive(deviceId);
    if (name.isNotEmpty) _link.notePortalDisplayName(name);
  }

  @override
  void dispose() {
    unawaited(_link.dispose());
    _demo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chain Smoker Live',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: CookTheme.bgTop,
      ),
      home: ActiveControllerScope(
        registry: ControllerRegistry.instance,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Column(
            children: [
              const _PortalHomeButton(),
              Expanded(
                child: _error != null
                    ? SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: Color(0xFFF4F4F5),
                              fontSize: 16,
                            ),
                          ),
                        ),
                      )
                    : _started
                        ? Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 430),
                              child: PortalWebShell(link: _link, demo: _demo),
                            ),
                          )
                        : const Center(
                            child: CircularProgressIndicator(
                              color: Color(0xFF22D3EE),
                            ),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Leaves Live and opens the portal controller list.
class _PortalHomeButton extends StatelessWidget {
  const _PortalHomeButton();

  void _open() {
    final base = Uri.base;
    final path = base.path;
    final idx = path.indexOf('/live/');
    final mount = idx > 0 ? path.substring(0, idx) : '/1pot';
    final home = Uri(
      scheme: base.scheme.isEmpty ? 'https' : base.scheme,
      host: base.host.isEmpty ? '1pot.chainsmoker.net' : base.host,
      port: base.hasPort ? base.port : null,
      path: mount.endsWith('/') ? mount : '$mount/',
    );
    unawaited(launchUrl(home, webOnlyWindowName: '_self'));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _open,
          icon: const Icon(Icons.home_outlined, color: Color(0xFFF4F4F5), size: 22),
          label: const Text(
            'Home',
            style: TextStyle(color: Color(0xFFF4F4F5), fontSize: 16),
          ),
        ),
      ),
    );
  }
}
