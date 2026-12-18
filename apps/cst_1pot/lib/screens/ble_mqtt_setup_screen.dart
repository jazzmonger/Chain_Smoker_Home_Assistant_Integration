import 'dart:async';

import 'package:flutter/material.dart';

import '../app_setup_store.dart';
import '../ble/ble_provision_client.dart';
import '../more_ui.dart';
import '../widgets/cst_settings_list.dart';

/// Settings-only BLE: MQTT broker (stored on controller NVS).
class BleMqttSetupScreen extends StatefulWidget {
  const BleMqttSetupScreen({super.key});

  @override
  State<BleMqttSetupScreen> createState() => _BleMqttSetupScreenState();
}

class _BleMqttSetupScreenState extends State<BleMqttSetupScreen> {
  late final BleProvisionClient _ble;
  final _mqttBroker = TextEditingController();
  final _mqttPort = TextEditingController(text: '8883');
  final _mqttUser = TextEditingController();
  final _mqttPass = TextEditingController();
  final _mqttId = TextEditingController();

  String _status =
      'Optional cloud MQTT on the controller (history/status). Cook control uses home Wi-Fi MQTT on the controller, not the cloud broker.';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ble = BleProvisionClient.claimForSetup();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await AppSetupStore.loadNetworkPrefs();
    if (!mounted) return;
    setState(() {
      _mqttBroker.text = prefs['mqttBroker'] ?? '';
      _mqttPort.text = prefs['mqttPort'] ?? '8883';
      _mqttUser.text = prefs['mqttUser'] ?? '';
      _mqttPass.text = prefs['mqttPass'] ?? '';
      _mqttId.text = prefs['mqttId'] ?? '';
    });
  }

  @override
  void dispose() {
    unawaited(_ble.releaseFromSetup());
    _mqttBroker.dispose();
    _mqttPort.dispose();
    _mqttUser.dispose();
    _mqttPass.dispose();
    _mqttId.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _status = 'Working...';
    });
    try {
      await action();
    } catch (e) {
      setState(() => _status = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scanConnect() async {
    await _run(() async {
      setState(() => _status = 'Scanning for CST1Pot...');
      final name = await _ble.scanAndConnect();
      setState(() => _status = 'Connected to $name. Tap Send when ready.');
    });
  }

  Future<void> _pushConfig() async {
    await _run(() async {
      final broker = _mqttBroker.text.trim();
      if (broker.isEmpty) {
        setState(() => _status = 'Enter MQTT broker host.');
        return;
      }
      await _ble.sendCfg('MQTT_BROKER', broker);
      await _ble.sendCfg('MQTT_PORT', _mqttPort.text.trim());
      if (_mqttUser.text.isNotEmpty) {
        await _ble.sendCfg('MQTT_USER', _mqttUser.text.trim());
      }
      if (_mqttPass.text.isNotEmpty) {
        await _ble.sendCfg('MQTT_PASS', _mqttPass.text);
      }
      if (_mqttId.text.isNotEmpty) {
        await _ble.sendCfg('MQTT_ID', _mqttId.text.trim());
      }
      await AppSetupStore.saveNetworkPrefs(
        mqttBroker: broker,
        mqttPort: int.tryParse(_mqttPort.text.trim()),
        mqttUser: _mqttUser.text.trim().isEmpty ? null : _mqttUser.text.trim(),
        mqttPass: _mqttPass.text.isEmpty ? null : _mqttPass.text,
        mqttId: _mqttId.text.trim().isEmpty ? null : _mqttId.text.trim(),
      );
      await _ble.disconnect();
      setState(
        () => _status =
            'Saved on controller. Enable MQTT on the panel when you are ready.',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MoreUi.bg,
      appBar: AppBar(
        backgroundColor: MoreUi.bg,
        title: const Text('MQTT broker'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text(_status, style: MoreUi.captionStyle),
            const SizedBox(height: 12),
            CstSettingsSection(
              header: 'Bluetooth',
              footer: 'Stand near the controller. Phone Bluetooth must be on.',
              children: [
                CstSettingsRow(
                  title: 'Scan and connect',
                  value: 'BLE',
                  showChevron: true,
                  onTap: _busy ? null : _scanConnect,
                ),
              ],
            ),
            CstSettingsSection(
              header: 'MQTT broker',
              footer:
                  'Optional. Cloud status only — not used for Heat, Smoke, or setpoint from the phone.',
              children: [
                _field('Broker host', _mqttBroker),
                _field('Port', _mqttPort),
                _field('Username', _mqttUser),
                _field('Password', _mqttPass, obscure: true),
                _field('Device ID', _mqttId),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _pushConfig,
              child: const Text('Send to controller (BLE)'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController ctrl, {
    String? hint,
    bool obscure = false,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: ctrl,
        obscureText: obscure,
        autocorrect: false,
        style: MoreUi.fieldTextStyle,
        decoration: MoreUi.outlinedField(label: label, hint: hint),
      ),
    );
  }
}
