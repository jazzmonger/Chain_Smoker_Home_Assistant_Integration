import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_setup_store.dart';
import '../ble/ble_provision_client.dart';
import '../esphome_link.dart';
import '../link_trace.dart';
import '../more_ui.dart';
import '../phone_tunnel.dart';
import '../tailscale_oauth.dart';
import '../tailscale_oauth_config.dart';
import '../tailscale_platform.dart';
import '../tailscale_remote_provision.dart';
import '../widgets/cst_settings_list.dart';
import '../widgets/tailscale_setup_wizard.dart';
import 'tailnet_host_screen.dart';
import 'tailscale_key_screen.dart';

/// Owner tailnet: guided setup, PKCE sign-in, manual keys, BLE to grill, phone tunnel.
class RemoteAccessScreen extends StatefulWidget {
  const RemoteAccessScreen({
    super.key,
    required this.link,
    required this.onReprovision,
    this.path = const ['Remote access'],
  });

  final EsphomeLink link;
  final VoidCallback onReprovision;
  final List<String> path;

  @override
  State<RemoteAccessScreen> createState() => _RemoteAccessScreenState();
}

class _RemoteAccessScreenState extends State<RemoteAccessScreen> {
  final _grillKey = TextEditingController();
  final _phoneKey = TextEditingController();
  final _scroll = ScrollController();
  final _phoneSectionKey = GlobalKey();
  String _status =
      'Follow the steps below to use your own Tailscale account. '
      'Stand next to the controller for Bluetooth.';
  bool _busy = false;
  bool _phoneJoinInProgress = false;
  String _phoneFeedback = '';
  bool _phoneFeedbackError = false;
  bool _phoneFeedbackSuccess = false;
  String? _phoneKeyFieldError;
  int _wizardStep = 0;
  String? _grillTailnetIp;
  bool? _blePaired;
  int? _activePairCode;

  @override
  void initState() {
    super.initState();
    _phoneKey.addListener(_onPhoneKeyEdited);
    widget.link.state.addListener(_onLinkState);
    _loadPersisted();
    unawaited(_bootstrapBle());
    unawaited(widget.link.refreshPhoneTunnelLiveStatus());
  }

  void _onLinkState() {
    if (mounted) setState(() {});
  }

  void _onPhoneKeyEdited() {
    final raw = TailscaleRemoteProvision.normalizeAuthKey(_phoneKey.text);
    final hint = raw.isEmpty
        ? null
        : TailscaleRemoteProvision.phoneEnrollKeyHint(raw);
    if (hint == _phoneKeyFieldError) return;
    setState(() => _phoneKeyFieldError = hint);
  }

  void _setPhoneFeedback(
    String message, {
    bool error = false,
    bool success = false,
  }) {
    _phoneFeedback = message;
    _phoneFeedbackError = error;
    _phoneFeedbackSuccess = success;
  }

  void _scrollToPhoneSection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _phoneSectionKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.1,
      );
    });
  }

  void _retryPhoneJoin() {
    if (_busy) return;
    unawaited(_joinPhoneWithManualKey());
  }

  void _showPhoneSnack(String message, {bool error = false, VoidCallback? onRetry}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
        action: onRetry == null ? null : SnackBarAction(label: 'Retry', onPressed: onRetry),
        backgroundColor: error ? MoreUi.statusError : MoreUi.card,
        duration: Duration(seconds: error ? 6 : 4),
      ),
    );
  }

  Future<void> _bootstrapBle() async {
    await _ensureBleForRemote(quiet: true);
    await _refreshBlePairState();
  }

  /// Remote access always needs GATT; LAN/MQTT cook link does not keep BLE up.
  Future<bool> _ensureBleForRemote({bool quiet = false}) async {
    if (widget.link.ble.isConnected) {
      if (mounted) setState(() {});
      return true;
    }
    if (!quiet && mounted) {
      setState(() {
        _busy = true;
        _status = 'Connecting Bluetooth to the grill…';
      });
    }
    final ok = await widget.link.ensureBleConnectedToGrill();
    if (!mounted) return ok;
    setState(() {
      if (!quiet) _busy = false;
      if (!ok) {
        _status =
            'Bluetooth not connected. Stand next to the controller, then tap '
            'Re-pair Bluetooth or Send to grill again.';
      } else if (!quiet) {
        _status = 'Bluetooth connected. Pair if needed, then send the grill key.';
      }
    });
    return ok;
  }

  bool _statusIndicatesNotPaired() {
    final s = _status.toLowerCase();
    return s.contains('not paired') || s.contains('pair first');
  }

  bool _needsBleRepair(bool bleConnected) {
    if (_blePaired == true) return false;
    if (_statusIndicatesNotPaired()) return true;
    if (!bleConnected) return false;
    if (_blePaired == false) return true;
    return false;
  }

  String _formatError(Object e) {
    if (e is StateError) return e.message;
    final t = e.toString();
    if (t.startsWith('Bad state: ')) {
      return t.substring('Bad state: '.length);
    }
    return t;
  }

  Future<void> _refreshBlePairState() async {
    final ble = widget.link.ble;
    if (!ble.isConnected) {
      if (!mounted) return;
      setState(() => _blePaired = false);
      return;
    }
    final paired = await ble.fetchPairedFromGrill();
    if (!mounted) return;
    setState(() => _blePaired = paired);
  }

  Future<void> _repairBluetooth() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _activePairCode = null;
      _status = 'Preparing Bluetooth re-pair...';
    });
    final ble = widget.link.ble;
    try {
      if (!ble.isConnected) {
        final linked = await widget.link.ensureBleConnectedToGrill();
        if (!linked) {
          throw StateError(
            'No controller found nearby. Stand next to the grill and try again.',
          );
        }
      }
      final alreadyPaired = await ble.fetchPairedFromGrill();
      if (alreadyPaired) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _blePaired = true;
          _status =
              'Grill confirms paired. Send the Tailscale key below. '
              'If send still fails, use Re-pair again and tap Allow on the panel.';
        });
        return;
      }
      final codeNum = await ble.readPairCode();
      if (!mounted) return;
      if (codeNum == BleProvisionClient.pairCodeNotNeeded) {
        setState(() {
          _busy = false;
          _blePaired = true;
          _activePairCode = null;
          _status = 'Controller confirms this phone is paired.';
        });
        return;
      }
      final code = BleProvisionClient.formatPairCode(codeNum);
      setState(() {
        _activePairCode = codeNum;
        _status =
            'Pairing code $code. When it matches the panel, tap Allow on the '
            'controller, then Pair on the phone.';
      });
      if (!mounted) return;
      final nav = Navigator.of(context, rootNavigator: true);
      var pairingCanceled = false;
      unawaited(
        ble.waitUntilPaired().then((_) {
          if (pairingCanceled) return;
          if (nav.mounted) nav.pop(true);
        }).catchError((Object _) {
          if (pairingCanceled) return;
          if (nav.mounted) nav.pop(false);
        }),
      );
      final paired = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: MoreUi.card,
          title: Text(
            'Re-pair Bluetooth',
            style: TextStyle(color: MoreUi.text),
          ),
          content: Text(
            'Pairing code: $code\n\n'
            'The panel should show the same code. Tap Allow on the controller, then Pair on the phone.',
            style: MoreUi.captionStyle,
          ),
          actions: [
            TextButton(
              onPressed: () {
                pairingCanceled = true;
                Navigator.pop(ctx, false);
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (paired != true) {
        setState(() {
          _busy = false;
          _activePairCode = null;
          _status = paired == false
              ? 'Pairing canceled. Tap Re-pair when ready.'
              : 'Pairing failed. Tap Re-pair to try again.';
        });
        return;
      }
      setState(() {
        _busy = false;
        _blePaired = true;
        _activePairCode = null;
        _status =
            'Bluetooth paired. Send the grill Tailscale key again when ready.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _blePaired = false;
        _activePairCode = null;
        _status = _formatError(e);
      });
    }
  }

  Future<void> _loadPersisted() async {
    final step = await AppSetupStore.loadTailscaleSetupStep();
    final ip = await AppSetupStore.loadTailnetHost();
    if (!mounted) return;
    setState(() {
      _wizardStep = step;
      _grillTailnetIp = ip;
    });
  }

  @override
  void dispose() {
    widget.link.state.removeListener(_onLinkState);
    _phoneKey.removeListener(_onPhoneKeyEdited);
    _grillKey.dispose();
    _phoneKey.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _phoneFeedbackBanner() {
    if (_phoneJoinInProgress) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: MoreUi.cyan,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _phoneFeedback.isEmpty
                    ? 'Joining phone to Tailscale (up to 90 s)...'
                    : _phoneFeedback,
                style: MoreUi.captionStyle.copyWith(color: MoreUi.statusBusy),
              ),
            ),
          ],
        ),
      );
    }
    if (_phoneFeedback.isEmpty) return const SizedBox.shrink();
    final color = _phoneFeedbackError
        ? MoreUi.statusError
        : (_phoneFeedbackSuccess ? MoreUi.cyan : MoreUi.muted);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: MoreUi.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _phoneFeedbackError
                ? MoreUi.statusError
                : (_phoneFeedbackSuccess ? MoreUi.cyan : MoreUi.border),
          ),
        ),
        child: Text(
          _phoneFeedback,
          style: MoreUi.captionStyle.copyWith(color: color),
        ),
      ),
    );
  }

  Widget _buildPhoneKeyPanel({bool compact = false}) {
    return KeyedSubtree(
      key: _phoneSectionKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact)
            Text(
              'Phone VPN uses its own one-time key (not the grill key). '
              'If join hangs, turn off the Tailscale iOS app and retry. '
              'On LTE you can use the Tailscale app only — in-app phone VPN is optional.',
              style: MoreUi.captionStyle,
            ),
          if (!compact) const SizedBox(height: 8),
          TextField(
            controller: _phoneKey,
            enabled: !_phoneJoinInProgress,
            autocorrect: false,
            obscureText: true,
            style: MoreUi.fieldTextStyle,
            decoration: MoreUi.outlinedField(
              label: 'Phone one-time key',
              hint: 'tskey-auth-...',
            ).copyWith(errorText: _phoneKeyFieldError),
          ),
          _phoneFeedbackBanner(),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _phoneJoinInProgress
                ? null
                : () => unawaited(_joinPhoneWithManualKey(requireField: true)),
            style: FilledButton.styleFrom(
              backgroundColor: MoreUi.blue,
              foregroundColor: MoreUi.text,
              minimumSize: const Size.fromHeight(46),
            ),
            child: Text(
              _phoneJoinInProgress ? 'Joining phone...' : 'Join phone with this key',
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _phoneJoinInProgress
                ? null
                : () => unawaited(_confirmResetPhoneVpn()),
            style: OutlinedButton.styleFrom(
              foregroundColor: MoreUi.muted,
              side: BorderSide.none,
              backgroundColor: MoreUi.field,
              minimumSize: const Size.fromHeight(44),
            ),
            child: const Text('Reset phone VPN'),
          ),
        ],
      ),
    );
  }

  Future<void> _setWizardStep(int step) async {
    setState(() => _wizardStep = step);
    await AppSetupStore.saveTailscaleSetupStep(step);
  }

  Future<void> _launchExternal(String url) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!mounted) return;
    if (!ok) {
      setState(() => _status = 'Could not open browser for $url');
    }
  }

  Future<void> _openTailscaleStart() => _launchExternal(
        TailscaleOAuthConfig.tailscaleStartUrl,
      );

  Future<void> _openTailscaleAuthKeys() async {
    await _launchExternal(TailscaleOAuthConfig.adminAuthKeysUrl);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Create a one-time key, then paste it in the step above.'),
        duration: Duration(seconds: 4),
      ),
    );
  }

  static const _tsMock = bool.fromEnvironment('CST_TS_MOCK');

  /// In-app Tailscale sign-in: auto-generates a one-time key and fills the field.
  /// Sending to the grill stays a separate tap (Bluetooth).
  Future<void> _getKeyInApp(String device, {bool mock = false, bool googleInWebView = false}) async {
    final key = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => TailscaleKeyScreen(
          deviceLabel: device,
          googleInWebView: googleInWebView,
          mockAsset: mock ? 'assets/tailscale_mock/index.html' : null,
        ),
      ),
    );
    if (!mounted || key == null || !TailscaleRemoteProvision.isAuthKey(key)) return;
    final masked = TailscaleRemoteProvision.maskAuthKey(key);
    (device == 'phone' ? _phoneKey : _grillKey).text = key;
    if (device == 'phone') {
      // Phone: join right away (same as tapping Join phone VPN).
      if (mock) {
        // Test path: prove the trigger without touching the real VPN identity.
        LinkTrace.instance.tskey('auto-join: phone key $masked -> join (mock, dry run; no real join)');
        setState(() {
          _busy = true;
          _phoneJoinInProgress = true;
          _setPhoneFeedback('Joining phone to your tailnet…');
          _status = 'Joining phone to your tailnet… (test, no real join)';
        });
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        if (!mounted) return;
        setState(() {
          _busy = false;
          _phoneJoinInProgress = false;
          _setPhoneFeedback('Phone joined your tailnet (test).', success: true);
          _status = 'Phone joined your tailnet (test: dry run, VPN unchanged).';
        });
        _showPhoneSnack('Phone joined your tailnet (test)');
        return;
      }
      LinkTrace.instance.tskey('auto-join: phone key $masked -> joining phone VPN');
      await _joinPhoneWithManualKey();
      return;
    }
    // Grill: move straight on. If Bluetooth is already up and paired, send the
    // key now; otherwise keep it and say exactly what's next. Mock keys are
    // never sent to a real grill.
    final ble = widget.link.ble;
    final canSend = !mock && ble.isConnected && _blePaired == true && !_busy;
    LinkTrace.instance.tskey(canSend
        ? 'auto-continue: grill key -> sending over Bluetooth'
        : 'auto-continue: grill key saved; BLE ${ble.isConnected ? 'connected' : 'not connected'}, '
            'paired=${_blePaired == true}${mock ? ', mock (not sent)' : ''}');
    if (canSend) {
      _showPhoneSnack('Grill key saved. Sending to grill…');
      await _provisionGrillKey(key, label: 'Grill:');
      return;
    }
    setState(() {
      _status = mock
          ? 'Test grill key saved ($masked). Not sent: test keys never go to the grill.'
          : 'Grill key saved ($masked). Next: stand next to the grill and tap '
              '${ble.isConnected ? 'Send to grill' : 'Pair Bluetooth'}. The key is sent from there.';
    });
    _showPhoneSnack('Grill key saved');
  }

  Future<void> _disableGrillExpiryInApp({bool mock = false}) async {
    final ip = mock ? '100.69.238.112' : (_grillTailnetIp ?? '');
    final needles = <String>[
      if (ip.isNotEmpty) ip,
      if (!mock) ...['chainsmoker1pot', 'esp32-'],
    ];
    final r = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => TailscaleKeyScreen(
          mode: TailscaleKeyMode.expiry,
          expiryNeedles: needles,
          mockAsset: mock ? 'assets/tailscale_mock/index.html' : null,
        ),
      ),
    );
    if (!mounted) return;
    if (r == 'expiry-disabled') {
      setState(() => _status = 'Grill key expiry is off.');
    }
  }

  Future<void> _offerExpiryStep() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Last step: keep your grill connected'),
        content: const Text(
          'Tailscale expires device keys after 180 days. Turn that off for your grill now? '
          'We open your Tailscale machines page and do it for you.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Turn off expiry')),
        ],
      ),
    );
    if (go == true && mounted) await _disableGrillExpiryInApp();
  }

  Future<bool> _provisionGrillKey(String key, {required String label}) async {
    if (!await _ensureBleForRemote()) {
      return false;
    }
    setState(() {
      _busy = true;
      _status = '$label Sending key to grill over Bluetooth...';
    });
    try {
      await TailscaleRemoteProvision.sendGrillAuthKey(widget.link.ble, key);
      setState(() => _status = 'Waiting for grill on Tailscale...');
      final ip = await TailscaleRemoteProvision.waitForGrillTailnetIp(
        widget.link.ble,
      );
      if (ip != null) {
        await AppSetupStore.saveTailnetHost(ip);
      }
      if (!mounted) return false;
      setState(() {
        _busy = false;
        _grillTailnetIp = ip;
        _status = ip == null
            ? _grillTailnetFailureMessage(widget.link.ble.lastStatusText)
            : 'Grill joined at $ip.';
      });
      if (ip != null) unawaited(_offerExpiryStep());
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() {
        _busy = false;
        _status = _formatError(e);
      });
      unawaited(_refreshBlePairState());
      return false;
    }
  }

  Future<bool> _sendGrillKeyFromField() async {
    final raw = TailscaleRemoteProvision.normalizeAuthKey(_grillKey.text);
    if (!TailscaleRemoteProvision.isAuthKey(raw)) {
      setState(
        () => _status =
            'Paste a one-time tskey-auth-... from Tailscale admin Keys.',
      );
      return false;
    }
    return _provisionGrillKey(raw, label: 'Grill:');
  }

  Future<void> _signInTailscaleForGrill() async {
    if (!TailscaleOAuth.isConfigured) {
      setState(
        () => _status =
            'In-app sign-in needs the CST OAuth client in tailscale_oauth_baked.dart. '
            'Use the Keys page and paste a one-time key instead.',
      );
      await _openTailscaleAuthKeys();
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Opening Tailscale sign-in...';
    });
    try {
      final grillKey = await TailscaleOAuth.fetchOneTimeAuthKey();
      if (!mounted) return;
      await _provisionGrillKey(grillKey, label: 'Grill:');
      unawaited(_refreshBlePairState());
    } on TailscaleOAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = e.toString();
      });
    }
  }

  Future<void> _signInTailscaleForPhone() async {
    if (!TailscaleOAuth.isConfigured) {
      await _openTailscaleAuthKeys();
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Opening Tailscale sign-in for phone...';
    });
    LinkTrace.instance.enroll('phone OAuth: opening Tailscale sign-in');
    try {
      final phoneKey = await TailscaleOAuth.fetchOneTimeAuthKey();
      await AppSetupStore.savePhoneTailscaleAuthKey(phoneKey);
      LinkTrace.instance.enroll(
        'phone OAuth: one-time key saved ${TailscaleRemoteProvision.maskAuthKey(phoneKey)}',
      );
      if (!mounted) return;
      await _joinPhone(freshAuthKey: true);
    } on TailscaleOAuthException catch (e) {
      LinkTrace.instance.enroll('phone OAuth failed: ${e.message}');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = e.message;
      });
    } catch (e) {
      LinkTrace.instance.enroll('phone OAuth failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = e.toString();
      });
    }
  }

  String _grillTailnetFailureMessage(String bleStatus) {
    final t = bleStatus.toLowerCase();
    if (t.contains('tailscale key saved')) {
      return 'Grill stored the key. On the controller: Settings hub page 4/4 > VPN > Connect. '
          'One-time keys expire — if connect fails, create a new key and use Send to grill again.';
    }
    if (t.contains('tailscale error')) {
      return bleStatus;
    }
    return 'Key sent. No grill tailnet IP yet (expect BLE: tailnet ip 100.x). '
        'Check Link log. VPN needs IDF firmware on the controller.';
  }

  Future<void> _joinPhoneWithManualKey({bool requireField = false}) async {
    _scrollToPhoneSection();
    final raw = TailscaleRemoteProvision.normalizeAuthKey(_phoneKey.text);
    final saved = await AppSetupStore.loadPhoneTailscaleAuthKey();
    var freshAuthKey = false;
    if (raw.isNotEmpty) {
      final hint = TailscaleRemoteProvision.phoneEnrollKeyHint(raw);
      if (hint != null) {
        setState(() {
          _setPhoneFeedback(hint, error: true);
          _status = hint;
        });
        _showPhoneSnack(hint, error: true);
        return;
      }
      final stored = await AppSetupStore.savePhoneTailscaleAuthKey(raw);
      if (stored) {
        LinkTrace.instance.enroll(
          'phone manual key saved ${TailscaleRemoteProvision.maskAuthKey(raw)}',
        );
      }
      if (!stored) {
        const msg = 'Could not save phone key. Check the paste.';
        setState(() {
          _setPhoneFeedback(msg, error: true);
          _status = msg;
        });
        _showPhoneSnack(msg, error: true);
        return;
      }
      freshAuthKey = true;
    } else if (requireField || saved == null || saved.isEmpty) {
      final wasJoined = await AppSetupStore.loadPhoneTunnelJoined();
      if (!requireField && wasJoined) {
        await _joinPhone(freshAuthKey: false);
        return;
      }
      const msg =
          'Paste a one-time tskey-auth-... for this iPhone (not the grill key).';
      setState(() {
        _setPhoneFeedback(msg, error: true);
        _status = msg;
      });
      _showPhoneSnack(msg, error: true);
      return;
    }
    await _joinPhone(freshAuthKey: freshAuthKey);
  }

  Future<void> _confirmResetPhoneVpn() async {
    _scrollToPhoneSection();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MoreUi.card,
        title: Text(
          'Reset phone VPN?',
          style: TextStyle(color: MoreUi.text),
        ),
        content: Text(
          'Clears this phone\'s tailnet node, saved enroll key, and tunnel state. '
          'You will need a new one-time key from Tailscale admin.',
          style: MoreUi.captionStyle,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _resetPhoneVpn();
  }

  Future<void> _resetPhoneVpn() async {
    setState(() {
      _phoneJoinInProgress = true;
      _setPhoneFeedback('Resetting phone VPN...');
      _phoneFeedbackError = false;
      _phoneFeedbackSuccess = false;
    });
    try {
      await TailscalePlatform.abortPhoneTunnel(wipeDisk: true);
      PhoneTunnel.clearEnrollBlock();
      await AppSetupStore.clearPhoneTailscaleAuthKey();
      await AppSetupStore.clearPhoneNodeHostname();
      await AppSetupStore.savePhoneTunnelJoined(false);
      if (!mounted) return;
      widget.link.state.value = widget.link.state.value.copyWith(
        phoneTunnelUp: false,
      );
      const done =
          'Phone VPN reset. Paste a new one-time auth key for the phone only, '
          'then tap Join phone with this key.';
      setState(() {
        _busy = false;
        _phoneJoinInProgress = false;
        _phoneKey.clear();
        _phoneKeyFieldError = null;
        _setPhoneFeedback(done, success: true);
        _status = done;
      });
      _showPhoneSnack('Phone VPN reset complete.');
    } catch (e) {
      if (!mounted) return;
      final msg = 'Reset failed: ${_formatError(e)}';
      setState(() {
        _phoneJoinInProgress = false;
        _setPhoneFeedback(msg, error: true);
        _status = msg;
      });
      _showPhoneSnack(msg, error: true);
    }
  }

  Future<void> _clearGrillTailnetIp() async {
    await AppSetupStore.clearTailnetHost();
    setState(() {
      _grillTailnetIp = null;
      _status = 'Cleared saved grill tailnet IP. Send a fresh grill key when ready.';
    });
  }

  Future<void> _joinPhone({bool freshAuthKey = false}) async {
    _scrollToPhoneSection();
    final progress = freshAuthKey
        ? 'Joining phone to Tailscale (new key, up to 90 s)...'
        : 'Starting phone tailnet node...';
    setState(() {
      _busy = true;
      _phoneJoinInProgress = true;
      _phoneFeedbackError = false;
      _phoneFeedbackSuccess = false;
      _setPhoneFeedback(progress);
      _status = progress;
    });
    try {
      final tunnel = await PhoneTunnel.ensureResilient(
        resetIdentity: freshAuthKey,
        retryOnce: !freshAuthKey,
      );
      if (!mounted) return;
      widget.link.state.value = widget.link.state.value.copyWith(
        phoneTunnelUp: tunnel.up,
        tailnetLinked: tunnel.up || widget.link.state.value.tailnetLinked,
      );
      unawaited(widget.link.refreshPhoneTunnelLiveStatus());
      if (tunnel.up) {
        final ips = tunnel.ips.isEmpty ? '' : ' ${tunnel.ips}';
        final ok = 'Phone joined your tailnet$ips.';
        setState(() {
          _busy = false;
          _phoneJoinInProgress = false;
          _setPhoneFeedback(ok, success: true);
          _status = ok;
        });
        _showPhoneSnack('Phone VPN connected$ips.');
        if (_wizardStep == TailscaleSetupWizard.stepCount - 1) {
          unawaited(_setWizardStep(TailscaleSetupWizard.stepCount));
        }
        unawaited(widget.link.ensureConnected());
      } else {
        final detail = tunnel.message.trim().isEmpty
            ? 'unknown error'
            : tunnel.message.trim();
        final hint = detail.contains('enroll ticket')
            ? 'Get a new phone key to retry.'
            : 'Tap Retry.';
        final fail = 'Phone join failed: $detail. $hint';
        LinkTrace.instance.tskey('phone join failed: $detail');
        setState(() {
          _busy = false;
          _phoneJoinInProgress = false;
          _setPhoneFeedback(fail, error: true);
          _status = fail;
        });
        _showPhoneSnack('Phone join failed: $detail', error: true, onRetry: _retryPhoneJoin);
      }
    } catch (e) {
      if (!mounted) return;
      final msg = 'Phone join failed: ${_formatError(e)}. Tap Retry.';
      LinkTrace.instance.tskey('phone join failed: ${_formatError(e)}');
      setState(() {
        _busy = false;
        _phoneJoinInProgress = false;
        _setPhoneFeedback(msg, error: true);
        _status = msg;
      });
      _showPhoneSnack(msg, error: true, onRetry: _retryPhoneJoin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.link.state.value;
    final inAppVpn = s.phoneTunnelUp;
    final cookOnTailnet = s.tailnetLinked && s.connected;
    final ble = widget.link.ble.isConnected;
    final oauthReady = TailscaleOAuth.isConfigured;
    final needsRepair = _needsBleRepair(ble);
    return GxSettingsScaffold(
      path: widget.path,
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            _status,
            style: MoreUi.captionStyle.copyWith(
              color: needsRepair ? MoreUi.statusError : null,
            ),
          ),
          if (_activePairCode != null) ...[
            const SizedBox(height: 8),
            Text(
              BleProvisionClient.formatPairCode(_activePairCode!),
              style: TextStyle(
                color: MoreUi.cyan,
                fontSize: 32,
                fontWeight: FontWeight.w600,
                letterSpacing: 4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
          if (needsRepair) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: MoreUi.blue,
                  foregroundColor: MoreUi.text,
                ),
                onPressed: _busy ? null : _repairBluetooth,
                child: Text(_busy ? 'Re-pairing...' : 'Re-pair Bluetooth'),
              ),
            ),
          ],
          const SizedBox(height: 12),
          ListenableBuilder(
            listenable: widget.link.commandPath,
            builder: (context, _) {
              return CstSettingsSection(
                children: [
                  CstSettingsRow(
                    title: 'Enable remote VPN commands',
                    subtitle:
                        'Your Tailscale stays up. Commands use it only when Wi-Fi and BLE are down.',
                    switchValue:
                        widget.link.commandPath.value.remoteVpnCommands,
                    onSwitchChanged: (on) =>
                        unawaited(widget.link.setRemoteVpnCommands(on)),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          CstSettingsSection(
            header: 'Tailscale account',
            children: [
              CstSettingsRow(
                title: 'Get grill key from Tailscale',
                subtitle: 'Sign in here; the app creates the key for you.',
                showChevron: true,
                enabled: !_busy,
                onTap: _busy ? null : () => _getKeyInApp('grill'),
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Get phone key from Tailscale',
                subtitle: 'Second one-time key, for this iPhone.',
                showChevron: true,
                enabled: !_busy,
                onTap: _busy ? null : () => _getKeyInApp('phone'),
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Turn off grill key expiry',
                subtitle: 'After the grill joins. Opens Tailscale machines.',
                showChevron: true,
                enabled: !_busy,
                onTap: _busy ? null : () => _disableGrillExpiryInApp(),
              ),
              if (_tsMock) ...[
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Test: Tailscale console (no auto-click)',
                  showChevron: true,
                  onTap: () => Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => const TailscaleKeyScreen(deviceLabel: 'grill', automate: false),
                    ),
                  ),
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Test: phone key + auto-join (mock, no real join)',
                  showChevron: true,
                  onTap: () => _getKeyInApp('phone', mock: true),
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Test: key screen (mock page)',
                  showChevron: true,
                  onTap: () => _getKeyInApp('grill', mock: true),
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Test: expiry screen (mock page)',
                  showChevron: true,
                  onTap: () => _disableGrillExpiryInApp(mock: true),
                ),
                CstSettingsRow(
                  showTopDivider: true,
                  title: 'Test: real key screen, Google in web view',
                  showChevron: true,
                  onTap: () => _getKeyInApp('grill', googleInWebView: true),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          TailscaleSetupWizard(
            step: _wizardStep,
            onStepChanged: _setWizardStep,
            bleConnected: ble,
            busy: _busy,
            oauthReady: oauthReady,
            phoneVpnUp: inAppVpn,
            grillTailnetIp: _grillTailnetIp,
            grillKeyController: _grillKey,
            phoneKeyController: _phoneKey,
            onOpenTailscaleStart: _openTailscaleStart,
            onOpenAuthKeys: _openTailscaleAuthKeys,
            onPairBluetooth: _repairBluetooth,
            onSendGrillKey: _sendGrillKeyFromField,
            onSignInWithTailscale: _signInTailscaleForPhone,
            onJoinPhoneWithManualKey: _joinPhoneWithManualKey,
            phoneKeyPanel: () => _buildPhoneKeyPanel(compact: true),
            phoneJoinInProgress: _phoneJoinInProgress,
          ),
          const SizedBox(height: 16),
          CstSettingsSection(
            header: 'Re-enter auth keys',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  'Use a new one-time key from Tailscale for each device. '
                  'Grill and phone must be different keys.',
                  style: MoreUi.captionStyle,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: TextField(
                  controller: _grillKey,
                  enabled: !_busy,
                  autocorrect: false,
                  obscureText: true,
                  style: MoreUi.fieldTextStyle,
                  decoration: MoreUi.outlinedField(
                    label: 'Grill one-time key',
                    hint: 'tskey-auth-...',
                  ),
                ),
              ),
              CstSettingsRow(
                title: 'Re-pair Bluetooth',
                subtitle: ble
                    ? 'Show code; tap Allow on the grill panel'
                    : 'Scans and connects, then pair',
                showChevron: false,
                enabled: !_busy,
                onTap: _busy ? null : _repairBluetooth,
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Send to grill again',
                subtitle: ble
                    ? (_blePaired == true
                        ? 'Over Bluetooth'
                        : 'Re-pair first if key send fails')
                    : 'Connects Bluetooth, then sends key',
                showChevron: false,
                enabled: !_busy,
                onTap: _busy
                    ? null
                    : () => unawaited(_sendGrillKeyFromField()),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: _buildPhoneKeyPanel(),
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Open Tailscale Keys',
                showChevron: false,
                enabled: !_busy,
                onTap: _busy ? null : _openTailscaleAuthKeys,
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Clear saved grill IP',
                subtitle: 'After a failed join or new tailnet IP',
                showChevron: false,
                enabled: !_busy,
                onTap: _busy ? null : _clearGrillTailnetIp,
              ),
            ],
          ),
          const SizedBox(height: 16),
          CstSettingsSection(
            header: 'Quick actions',
            children: [
              CstSettingsRow(
                title: 'Bluetooth to grill',
                subtitle: ble ? 'Connected' : 'Pair in Bluetooth setup',
                connected: ble,
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: oauthReady
                    ? 'Sign in (grill key)'
                    : 'Open Tailscale Keys',
                subtitle: oauthReady
                    ? 'One-tap one-time key for the controller.'
                    : 'Create a one-time key in Safari.',
                showChevron: false,
                enabled: !_busy && (oauthReady ? ble : true),
                onTap: _busy || (oauthReady && !ble)
                    ? null
                    : _signInTailscaleForGrill,
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Join phone VPN only',
                subtitle: 'After the grill is on your tailnet.',
                showChevron: false,
                enabled: !_busy,
                onTap: _busy ? null : _joinPhoneWithManualKey,
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'In-app phone VPN',
                subtitle: cookOnTailnet && !inAppVpn
                    ? 'Cook uses Tailscale iOS app or saved 100.x (not cst-phone node).'
                    : 'Userspace cst-phone node inside CST (not the Tailscale app).',
                value: inAppVpn
                    ? 'Up'
                    : (cookOnTailnet ? 'Cook OK' : 'Down'),
                valueColor: (inAppVpn || cookOnTailnet) ? MoreUi.cyan : null,
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Advanced: tailnet IP',
                showChevron: true,
                onTap: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const TailnetHostScreen(
                        path: [
                          'Settings',
                          'Connection',
                          'Away from home',
                          'Tailnet address',
                        ],
                      ),
                    ),
                  );
                },
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Bluetooth setup',
                subtitle: 'Pair again if remote setup fails.',
                showChevron: true,
                onTap: _busy ? null : widget.onReprovision,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
