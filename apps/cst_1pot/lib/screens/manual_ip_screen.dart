import 'dart:io';

import 'package:flutter/material.dart';

import '../controller_registry.dart';
import '../lan_host.dart';
import '../esphome_link.dart';
import '../tailnet_host.dart';
import '../more_ui.dart';
import '../widgets/cst_settings_list.dart';

/// Type the controller IPv4 and open MQTT to that address only.
class ManualIpScreen extends StatefulWidget {
  const ManualIpScreen({
    super.key,
    required this.link,
    this.onBluetooth,
    this.path = const ['Controller IP'],
  });

  final EsphomeLink link;
  final VoidCallback? onBluetooth;
  final List<String> path;

  @override
  State<ManualIpScreen> createState() => _ManualIpScreenState();
}

class _ManualIpScreenState extends State<ManualIpScreen> {
  final _ip = TextEditingController();
  bool _busy = false;
  String? _error;
  String _hint =
      'Controller IPv4 on your Wi-Fi. Split units use LAN MQTT port 1883; '
      'single-board units use LAN MQTT port 1883.';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await ControllerRegistry.instance.ensureLoaded();
    final profile = ControllerRegistry.instance.activeProfile;
    final manual = profile?.manualLanIp?.trim() ?? '';
    final discovered = profile?.discoveredLanIp?.trim() ?? '';
    final ip = LanHost.isIpv4(manual)
        ? manual
        : (LanHost.isIpv4(discovered) ? discovered : '');
    if (!mounted) return;
    if (ip.isNotEmpty) _ip.text = ip;
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  String _message(Object e) {
    final raw = e
        .toString()
        .replaceFirst('Exception: ', '')
        .replaceFirst('Invalid argument(s): ', '');
    if (e is SocketException || raw.contains('Connection refused')) {
      final host = _ip.text.trim();
      if (TailnetHost.isTailnetIpv4(host)) {
        return 'Tailnet $host is not reached by a normal TCP dial on the phone. '
            'Use Connect again on app 0.4.30+51 (routes through the in-app VPN). '
            'Keep Phone VPN up under Away from home.';
      }
      return 'Could not open a cook connection at $host (LAN MQTT 1883 on split units, '
          'MQTT 1883 on single-board). Check the IP in Settings on the controller panel '
          'and that the phone is on the same Wi-Fi.';
    }
    return raw;
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ControllerRegistry.instance.ensureLoaded();
      final id = ControllerRegistry.instance.activeDeviceId;
      if (id != null && id.isNotEmpty) {
        await ControllerRegistry.instance.setManualLanIp(id, _ip.text);
      }
      await widget.link.connectManualIpv4(_ip.text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rediscover() async {
    setState(() {
      _busy = true;
      _error = null;
      _hint = 'Looking up the controller...';
    });
    try {
      await widget.link.rediscoverControllerAddress();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GxSettingsScaffold(
      path: widget.path,
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text(_hint, style: MoreUi.captionStyle),
            const SizedBox(height: 12),
            CstSettingsSection(
              header: 'Controller on this network',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(
                    controller: _ip,
                    enabled: !_busy,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    style: MoreUi.fieldTextStyle,
                    decoration: MoreUi.outlinedField(
                      label: 'IPv4 address',
                      hint: '192.168.1.157 or 100.x tailnet',
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: MoreUi.statusError,
                        fontSize: 13,
                      ),
                    ),
                  ),
                CstSettingsRow(
                  title: _busy ? 'Connecting...' : 'Connect',
                  showChevron: false,
                  onTap: _busy ? null : _connect,
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Rediscover the new IP address of controller.',
                  showChevron: false,
                  onTap: _busy ? null : _rediscover,
                ),
              ],
            ),
            if (widget.onBluetooth != null) ...[
              const SizedBox(height: 16),
              CstSettingsSection(
                children: [
                  CstSettingsRow(
                    title: 'Bluetooth setup',
                    subtitle: 'Pair and let the controller report its address.',
                    showChevron: true,
                    onTap: _busy
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            widget.onBluetooth?.call();
                          },
                  ),
                ],
              ),
            ],
          ],
        ),
    );
  }
}
