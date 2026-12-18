import 'package:flutter/material.dart';

import '../app_setup_store.dart';
import '../more_ui.dart';
import '../tailnet_host.dart';
import '../widgets/cst_settings_list.dart';

/// Saved grill tailnet IP (100.x) for away-from-home MQTT when LAN is down.
class TailnetHostScreen extends StatefulWidget {
  const TailnetHostScreen({
    super.key,
    this.path = const ['Tailnet address'],
  });

  final List<String> path;

  @override
  State<TailnetHostScreen> createState() => _TailnetHostScreenState();
}

class _TailnetHostScreenState extends State<TailnetHostScreen> {
  final _ip = TextEditingController();
  String _status =
      'Filled automatically when you connect on home Wi-Fi and cst/live reports the controller tailnet IP. '
      'You can paste a 100.x address from tailscale status for bench testing.';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = await AppSetupStore.loadTailnetHost();
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) {
      _ip.text = saved;
    }
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final raw = _ip.text.trim();
    if (raw.isEmpty) {
      setState(() => _status = 'Enter a tailnet IPv4 (100.64.0.0 - 100.127.255.255).');
      return;
    }
    if (!TailnetHost.isTailnetIpv4(raw)) {
      setState(() => _status = 'Not a tailnet address. Use the grill 100.x from tailscale status.');
      return;
    }
    setState(() => _busy = true);
    await AppSetupStore.saveTailnetHost(raw);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = 'Saved. Away from home, the app will try this address after LAN fails.';
    });
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    await AppSetupStore.clearTailnetHost();
    _ip.clear();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = 'Cleared saved tailnet IP.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return GxSettingsScaffold(
      path: widget.path,
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text(_status, style: MoreUi.captionStyle),
            const SizedBox(height: 12),
            CstSettingsSection(
              header: 'Controller on Tailscale',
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
                      label: 'Tailnet IPv4',
                      hint: '100.113.192.57',
                    ),
                  ),
                ),
                CstSettingsRow(
                  title: 'Save',
                  showChevron: false,
                  onTap: _busy ? null : _save,
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Clear saved address',
                  showChevron: false,
                  onTap: _busy ? null : _clear,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
