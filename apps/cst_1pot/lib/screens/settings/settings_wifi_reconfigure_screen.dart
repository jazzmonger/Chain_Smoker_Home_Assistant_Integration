import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../app_setup_store.dart';
import '../../ble/ble_access.dart';
import '../../ble/ble_provision_client.dart';
import '../../controller_join_uri.dart';
import '../../controller_registry.dart';
import '../../esphome_link.dart';
import '../../lan_host.dart';
import '../../more_ui.dart';
import '../../onboarding_step.dart';
import '../../widgets/cst_settings_list.dart';

/// Change the Wi-Fi network the active controller is joined to.
class SettingsWifiReconfigureScreen extends StatefulWidget {
  const SettingsWifiReconfigureScreen({super.key, required this.link});

  final EsphomeLink link;

  @override
  State<SettingsWifiReconfigureScreen> createState() =>
      _SettingsWifiReconfigureScreenState();
}

class _SettingsWifiReconfigureScreenState
    extends State<SettingsWifiReconfigureScreen> {
  static const _minPassLen = 8;

  BleProvisionClient? _ble;
  var _busy = false;
  String _status = 'Stand next to the controller.';
  String? _error;
  int? _pairCode;
  List<String> _networks = const [];
  String? _ssid;
  final _pass = TextEditingController();
  final _manualSsid = TextEditingController();
  var _joinedIp = '';

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _pass.dispose();
    _manualSsid.dispose();
    final ble = _ble;
    _ble = null;
    if (ble != null) {
      unawaited(ble.releaseFromSetup());
    }
    super.dispose();
  }

  String get _deviceId =>
      (ControllerRegistry.instance.activeDeviceId ?? '').trim();

  String get _wantAdvert {
    final id = _deviceId;
    if (id.isEmpty) return '';
    return ControllerJoin(deviceId: id).bleAdvertName;
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _pairCode = null;
      _networks = const [];
      _ssid = null;
      _joinedIp = '';
      _status = 'Starting Bluetooth on this phone...';
    });
    try {
      await ensureBleReady();
      final adapter = await FlutterBluePlus.adapterState.first;
      if (adapter != BluetoothAdapterState.on) {
        throw StateError('Turn Bluetooth on, then try again.');
      }
      setState(
        () => _status =
            'Turning on Bluetooth on the controller so this phone stays connected...',
      );
      final bleOn = await widget.link.enableBluetoothForWifiChange();
      if (!bleOn) {
        throw StateError(
          'Bluetooth did not turn on. Keep this phone on the controller\'s current Wi-Fi, then try again.',
        );
      }
      final ble = _ble ?? BleProvisionClient.claimForSetup();
      _ble = ble;
      setState(() => _status = 'Looking for this controller...');
      final picked = await _findController(ble);
      setState(() => _status = 'Connecting to ${picked.name}...');
      final name = await ble.connectTo(
        picked.device,
        scanAdvertName: picked.name,
        scanRssi: picked.rssi,
      );
      setState(() => _status = 'Checking the pairing with $name...');
      final code = await ble.readPairCode();
      if (!mounted) return;
      if (code != BleProvisionClient.pairCodeNotNeeded) {
        setState(() {
          _pairCode = code;
          _status =
              'Check that ${BleProvisionClient.formatPairCode(code)} is on the panel and the phone. Tap Allow on the panel, then Pair on the phone.';
        });
      } else {
        setState(() => _status = 'This phone is already paired.');
      }
      await ble.waitUntilPaired();
      if (!mounted) return;
      setState(() {
        _pairCode = null;
        _status = 'Scanning for 2.4 GHz networks near the controller...';
      });
      final nets = await ble.scanSmokerWifiNetworks();
      if (!mounted) return;
      setState(() {
        _networks = nets;
        _busy = false;
        _status = nets.isEmpty
            ? 'No networks found. Type a 2.4 GHz name or scan again.'
            : 'Pick the network the controller should join.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _message(e);
        _status = 'Could not start the Wi-Fi change.';
      });
    }
  }

  Future<Cs1PotBleAdvert> _findController(BleProvisionClient ble) async {
    final want = _wantAdvert.toLowerCase();
    Object? lastError;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final found = await ble.scanNearby(timeout: const Duration(seconds: 8));
        Cs1PotBleAdvert? match;
        for (final row in found) {
          if (!row.isChainsmoker) continue;
          if (want.isNotEmpty && row.name.trim().toLowerCase() == want) {
            match = row;
            break;
          }
          final suffix = LanHost.grillMacSuffix6(_deviceId);
          if (suffix != null &&
              row.name.toLowerCase().endsWith(suffix.toLowerCase())) {
            match = row;
            break;
          }
        }
        if (match != null) return match;
        lastError = StateError(
          'This controller is not advertising. Stand next to it and try again.',
        );
      } catch (e) {
        lastError = e;
      }
      if (attempt < 3) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    throw lastError ??
        StateError(
          'This controller is not advertising. Stand next to it and try again.',
        );
  }

  Future<void> _rescanWifi() async {
    final ble = _ble;
    if (ble == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Scanning for 2.4 GHz networks near the controller...';
    });
    try {
      final nets = await ble.scanSmokerWifiNetworks(forceRescan: true);
      if (!mounted) return;
      setState(() {
        _networks = nets;
        _busy = false;
        _status = nets.isEmpty
            ? 'No networks found. Type a 2.4 GHz name or scan again.'
            : 'Pick the network the controller should join.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _message(e);
      });
    }
  }

  Future<void> _apply() async {
    final ble = _ble;
    if (ble == null || _busy) return;
    final ssid = (_ssid ?? _manualSsid.text).trim();
    final pass = _pass.text;
    if (ssid.isEmpty) {
      setState(() => _error = 'Wi-Fi network name is required.');
      return;
    }
    if (pass.isNotEmpty && pass.length < _minPassLen) {
      setState(
        () => _error =
            'Wi-Fi password must be at least $_minPassLen characters.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Sending the network to the controller...';
    });
    try {
      await ble.ensureProvisionConnection();
      await ble.sendCfg('WIFI_SSID', ssid);
      await ble.sendCfg('WIFI_PASS', pass);
      await AppSetupStore.saveWifiForSsid(ssid, pass);
      await ble.applyWifi();
      setState(() => _status = 'Waiting for the controller to join $ssid...');
      final ip = await ble.waitForWifiProvisionComplete();
      try {
        await ble.sendCfg('SETUP_STEP', PanelSetupStep.ready);
      } catch (_) {}
      await AppSetupStore.saveLastLanIp(ip, deviceId: _deviceId);
      await ControllerRegistry.instance.noteDiscoveredLanIp(_deviceId, ip);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _joinedIp = ip;
        _ssid = ssid;
        _status =
            'The controller joined $ssid at $ip. Bluetooth stays on. Put this phone on that same network.';
      });
      widget.link.startBackgroundReconnect();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _message(e);
        _status = 'The controller did not join that network.';
      });
    }
  }

  String _message(Object e) {
    final text = e.toString().replaceFirst('Bad state: ', '').trim();
    return text.isEmpty ? 'The Wi-Fi change failed.' : text;
  }

  @override
  Widget build(BuildContext context) {
    final showPicker = _joinedIp.isEmpty;
    return GxSettingsScaffold(
      path: const ['Settings', 'Connection', 'Wi-Fi', 'Change network'],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          CstSettingsSection(
            header: 'Status',
            footer:
                'Bluetooth stays on so this phone remains connected while the controller changes networks. The controller joins 2.4 GHz networks only.',
            children: [
              CstSettingsRow(
                title: _status,
                valueOnNewLine: true,
              ),
              if (_pairCode != null)
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Pair code',
                  value: BleProvisionClient.formatPairCode(_pairCode!),
                ),
              if (_error != null)
                CstSettingsRow(
                  showTopDivider: true,
                  title: _error!,
                  valueOnNewLine: true,
                ),
            ],
          ),
          if (showPicker && _networks.isNotEmpty)
            CstSettingsSection(
              header: 'Networks',
              children: [
                for (var i = 0; i < _networks.length; i++)
                  CstSettingsRow(
                    showTopDivider: i > 0,
                    title: _networks[i],
                    value: _ssid == _networks[i] ? 'Selected' : null,
                    showChevron: true,
                    onTap: _busy
                        ? null
                        : () => setState(() {
                              _ssid = _networks[i];
                              _manualSsid.clear();
                            }),
                  ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Scan again',
                  showChevron: true,
                  onTap: _busy ? null : () => unawaited(_rescanWifi()),
                ),
              ],
            ),
          if (showPicker)
            CstSettingsSection(
              header: 'Network and password',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: TextField(
                    controller: _manualSsid,
                    enabled: !_busy,
                    autocorrect: false,
                    style: TextStyle(color: MoreUi.text),
                    decoration: InputDecoration(
                      labelText: 'Network name',
                      hintText: _ssid ?? '2.4 GHz network',
                    ),
                    onChanged: (value) {
                      if (value.trim().isNotEmpty) {
                        setState(() => _ssid = value.trim());
                      }
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: TextField(
                    controller: _pass,
                    enabled: !_busy,
                    obscureText: true,
                    autocorrect: false,
                    style: TextStyle(color: MoreUi.text),
                    decoration: const InputDecoration(
                      labelText: 'Password',
                    ),
                  ),
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Join this network',
                  showChevron: true,
                  onTap: _busy ? null : () => unawaited(_apply()),
                ),
              ],
            ),
          if (_error != null && _joinedIp.isEmpty)
            CstSettingsSection(
              children: [
                CstSettingsRow(
                  title: 'Try again',
                  showChevron: true,
                  onTap: _busy ? null : () => unawaited(_start()),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
