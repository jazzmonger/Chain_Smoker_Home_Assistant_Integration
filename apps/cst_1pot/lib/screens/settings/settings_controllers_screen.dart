import 'dart:async';

import 'package:flutter/material.dart';

import '../../controller_catalog.dart';
import '../../controller_identity.dart';
import '../../controller_join_uri.dart';
import '../../controller_registry.dart';
import '../../lan_host.dart';
import '../../more_ui.dart';
import '../../secure_prefs.dart';
import '../../widgets/cst_settings_list.dart';
import 'share_controller_screen.dart';

/// Settings -> My controllers: pair, re-pair, remove (+ optional portal unlink).
class SettingsControllersScreen extends StatefulWidget {
  const SettingsControllersScreen({
    super.key,
    required this.onPairAgain,
    required this.onAddController,
    required this.onPairController,
    required this.onRemoveController,
  });

  static const route = '/settings/controllers';

  final VoidCallback onPairAgain;
  final VoidCallback onAddController;
  final Future<void> Function(String deviceId) onPairController;
  final Future<bool> Function(String deviceId, {required bool portalUnlink})
      onRemoveController;

  @override
  State<SettingsControllersScreen> createState() =>
      _SettingsControllersScreenState();
}

class _SettingsControllersScreenState extends State<SettingsControllersScreen> {
  List<ControllerCatalogEntry> _entries = [];
  var _loading = true;
  var _portalSignedIn = false;

  @override
  void initState() {
    super.initState();
    ControllerRegistry.instance.addListener(_onRegistry);
    unawaited(_reload());
  }

  @override
  void dispose() {
    ControllerRegistry.instance.removeListener(_onRegistry);
    super.dispose();
  }

  void _onRegistry() {
    if (!mounted) return;
    unawaited(_reload());
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    final session = await SecurePrefs.readPortalSession();
    final signedIn = session != null && session.isNotEmpty;
    final entries = await ControllerCatalog.loadMerged(forcePortalFetch: true);
    if (!mounted) return;
    setState(() {
      _portalSignedIn = signedIn;
      _entries = entries;
      _loading = false;
    });
  }

  String _idHint(String deviceId) {
    final suffix = LanHost.grillMacSuffix5(deviceId);
    if (suffix != null && suffix.isNotEmpty) return suffix;
    final norm = LanHost.normalizeDeviceId(deviceId) ?? deviceId.trim();
    return LanHost.stripLocalSuffix(norm);
  }

  String _hostLabel(ControllerCatalogEntry e) {
    return ControllerIdentity.fullC5LanHostname(
      deviceId: e.deviceId,
      profileLanHost: e.profile?.lanHost,
    );
  }

  /// Friendly name plus hostname, so Bench1 is not every unit on the phone.
  String _removeSubject(ControllerCatalogEntry e) {
    final host = _hostLabel(e);
    final name = e.label.trim();
    if (name.isEmpty ||
        name == host ||
        LanHost.isHardwareIdLabel(name, e.deviceId)) {
      return host;
    }
    return '$name ($host)';
  }

  Future<void> _confirmRemove(ControllerCatalogEntry entry) async {
    final portalDefault = entry.portalOnly;
    var portalUnlink = portalDefault;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1C1C1E),
              title: Text('Remove ${_removeSubject(entry)} from this phone?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Clears Wi-Fi and MQTT setup on this phone. '
                    'The controller keeps running.',
                  ),
                  if (_portalSignedIn) ...[
                    const SizedBox(height: 16),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: const Color(0xFF387DC5),
                      value: portalUnlink,
                      onChanged: (v) {
                        setLocal(() => portalUnlink = v ?? false);
                      },
                      title: const Text(
                        'Also remove from Online portal account',
                        style: TextStyle(fontSize: 15),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFF472B6),
                  ),
                  child: const Text('Remove'),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true || !mounted) return;

    final ok = await widget.onRemoveController(
      entry.deviceId,
      portalUnlink: _portalSignedIn && portalUnlink,
    );
    if (!mounted) return;
    final subject = _removeSubject(entry);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove $subject')),
      );
      return;
    }
    await _reload();
    if (!mounted) return;
    final stillThere = _entries.any(
      (e) =>
          e.localProvisioned &&
          (LanHost.deviceIdsMatch(e.deviceId, entry.deviceId) ||
              LanHost.deviceIdsMatch(_hostLabel(e), _hostLabel(entry))),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          stillThere ? 'Could not remove $subject' : 'Removed $subject',
        ),
      ),
    );
  }

  Future<void> _showControllerActions(ControllerCatalogEntry entry) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  _removeSubject(entry),
                  style: const TextStyle(
                    color: Color(0xFFFAFAFA),
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.bluetooth_searching, color: MoreUi.ble),
                title: const Text('Re-pair'),
                subtitle: const Text(
                  'Pair this phone with the controller over Bluetooth again.',
                ),
                onTap: () => Navigator.of(ctx).pop('pair'),
              ),
              if (_canShare(entry))
                ListTile(
                  leading: Icon(Icons.qr_code, color: MoreUi.cyan),
                  title: const Text('Share'),
                  subtitle: const Text(
                    'Show a QR code so another phone can join this controller.',
                  ),
                  onTap: () => Navigator.of(ctx).pop('share'),
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Color(0xFFF472B6)),
                title: const Text('Remove from phone'),
                subtitle: Text(
                  _portalSignedIn
                      ? 'Optional: also remove from your Online portal account.'
                      : 'Clears local Wi-Fi and MQTT setup on this phone.',
                ),
                onTap: () => Navigator.of(ctx).pop('remove'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'share') {
      final payload = ControllerJoinUri.encode(
        deviceId: entry.deviceId,
        displayName: _rowTitle(entry),
      );
      if (!mounted || payload == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ShareControllerScreen(
            deviceId: entry.deviceId,
            controllerName: _rowTitle(entry),
          ),
        ),
      );
      return;
    }
    if (action == 'pair') {
      await widget.onPairController(entry.deviceId);
      return;
    }
    if (action == 'remove') {
      await _confirmRemove(entry);
    }
  }

  bool _isActive(ControllerCatalogEntry e) {
    return LanHost.deviceIdsMatch(
      e.deviceId,
      ControllerRegistry.instance.activeDeviceId,
    );
  }

  /// Name on the title line. Hostname stays on the smaller line, lowercase.
  bool _canShare(ControllerCatalogEntry e) {
    if (!e.localProvisioned || e.profile == null) return false;
    return ControllerJoinUri.encode(deviceId: e.deviceId) != null;
  }

  String _rowTitle(ControllerCatalogEntry e) {
    final host = _hostLabel(e);
    final name = e.label.trim();
    if (name.isEmpty ||
        name == host ||
        LanHost.isHardwareIdLabel(name, e.deviceId)) {
      return host.toLowerCase();
    }
    return name.toUpperCase();
  }

  String _rowSubtitle(ControllerCatalogEntry e) {
    final host = _hostLabel(e).toLowerCase();
    final hint = _idHint(e.deviceId);
    final status = e.portalOnly
        ? (hint.isEmpty
            ? 'Portal only - not paired on this phone'
            : 'Portal only')
        : 'On this phone';
    if (_rowTitle(e) == host) return status;
    return '$host · $status';
  }

  Widget _controllerRow(int index, ControllerCatalogEntry e) {
    final active = _isActive(e);
    return Dismissible(
      key: ValueKey<String>(e.deviceId),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: const Color(0xFF52525B),
        child: const Text(
          'Remove',
          style: TextStyle(
            color: Color(0xFFF472B6),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      confirmDismiss: (_) async {
        await _confirmRemove(e);
        return false;
      },
      child: CstSettingsRow(
        showTopDivider: index > 0,
        title: _rowTitle(e),
        subtitle: _rowSubtitle(e),
        value: active ? 'Active' : null,
        valueColor: active ? MoreUi.cyan : null,
        radio: true,
        selected: active,
        onTap: () {
          unawaited(_showControllerActions(e));
        },
      ),
    );
  }

  Widget _body() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        CstSettingsSection(
          header: 'Controllers',
          footer: 'Tap a controller to re-pair or remove it. '
              'The blue mark is the controller selected on Control.',
          children: [
            for (var index = 0; index < _entries.length; index++)
              _controllerRow(index, _entries[index]),
            CstSettingsRow(
              showTopDivider: _entries.isNotEmpty,
              title: '+ Add controller',
              showChevron: true,
              onTap: widget.onAddController,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return GxSettingsScaffold(
      path: const ['Settings', 'My controllers'],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _body(),
    );
  }
}
