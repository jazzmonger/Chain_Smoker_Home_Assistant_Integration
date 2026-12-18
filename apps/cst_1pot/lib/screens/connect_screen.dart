import 'package:flutter/material.dart';

import '../app_setup_store.dart';
import '../ble/cs1pot_ble_constants.dart';
import '../lan_host.dart';
import '../more_ui.dart';

/// Manual LAN connect / edit saved hostname (filled automatically after BLE setup).
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    required this.onConnect,
    this.initialHost,
    this.autoConnect = false,
    this.onReconfigure,
  });

  final Future<void> Function(String host) onConnect;
  final String? initialHost;

  /// When true and a hostname is saved, connect as soon as the screen opens.
  final bool autoConnect;

  final VoidCallback? onReconfigure;

  static Future<String?> loadSavedHost() => AppSetupStore.loadTrustedHost();

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  late final TextEditingController _hostCtrl;
  bool _busy = false;
  bool _loading = true;
  bool _fromBleSetup = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _hostCtrl = TextEditingController();
    _loadHost();
  }

  Future<void> _loadHost() async {
    final saved = await AppSetupStore.loadTrustedHost();
    final fromStore = saved != null && saved.trim().isNotEmpty;
    final host = fromStore
        ? (LanHost.normalizeDisplay(saved) ?? saved.trim())
        : (widget.initialHost?.trim().isNotEmpty == true
              ? widget.initialHost!.trim()
              : '');
    if (!mounted) return;
    _hostCtrl.text = host;
    setState(() {
      _loading = false;
      _fromBleSetup = fromStore;
    });
    if (widget.autoConnect && host.isNotEmpty && mounted) {
      await _connect();
    }
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final host =
        LanHost.normalizeDisplay(_hostCtrl.text) ?? _hostCtrl.text.trim();
    if (host.isEmpty) {
      setState(() {
        _error = 'Hostname is required. Use Bluetooth setup or type it here.';
        _busy = false;
      });
      return;
    }
    try {
      if (!LanHost.isIpv4(host)) {
        final trusted = await AppSetupStore.loadTrustedHost();
        final want = LanHost.stripLocalSuffix(host).toLowerCase();
        final have = trusted == null
            ? ''
            : LanHost.stripLocalSuffix(trusted).toLowerCase();
        if (have.isEmpty || want != have) {
          setState(() {
            _error =
                'Use Bluetooth setup to learn this controller\'s hostname first.';
            _busy = false;
          });
          return;
        }
      }
      await widget.onConnect(host);
      if (await AppSetupStore.hasBleVerifiedHost()) {
        await AppSetupStore.markSetupDone(host: host);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reconfigure() {
    Navigator.of(context).pop();
    widget.onReconfigure?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Connect')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 40,
                      ),
                      child: IntrinsicHeight(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _fromBleSetup
                                  ? 'This hostname was saved when you paired over Bluetooth. '
                                        'Tap Connect to reach the controller on your Wi-Fi.'
                                  : 'Enter this controller\'s LAN hostname (${Cs1PotBle.lanHostPatternHint}). '
                                        'Bluetooth setup fills it from CST1Pot-XXXX automatically.',
                              style: const TextStyle(
                                color: Color(0xFF9CA3AF),
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _hostCtrl,
                              autocorrect: false,
                              enabled: !_busy,
                              style: MoreUi.fieldTextStyle,
                              scrollPadding: const EdgeInsets.all(80),
                              decoration: MoreUi.outlinedField(
                                label: 'Hostname',
                                hint: Cs1PotBle.lanHostPatternHint,
                              ),
                            ),
                            if (_error != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                _error!,
                                style: const TextStyle(
                                  color: Color(0xFFF472B6),
                                ),
                              ),
                            ],
                            const Spacer(),
                            FilledButton(
                              onPressed: _busy ? null : _connect,
                              child: _busy
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Connect'),
                            ),
                            if (widget.onReconfigure != null) ...[
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: _busy ? null : _reconfigure,
                                child: const Text('Reconfigure over Bluetooth'),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
