import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_setup_store.dart';
import '../controller_registry.dart';
import '../dev_portal_prefill.dart';
import '../esphome_link.dart';
import '../lan_host.dart';
import '../more_ui.dart';
import '../portal_api.dart';
import '../portal_smoker_alias.dart';
import '../push_notify.dart';
import '../models/device_state.dart';
import '../portal_smoker_push.dart';
import '../widgets/cst_settings_list.dart';

/// Email + password only. Hostname comes from LAN/BLE. Portal MQTT creds go to
/// the controller over home Wi-Fi when reachable, else Bluetooth — not a user setting.
class PortalAccountScreen extends StatefulWidget {
  const PortalAccountScreen({
    super.key,
    this.link,
    this.hostnameHint,
    this.grillLanHostname,
    this.onPortalAccountChanged,
    this.popOnVerifiedSignIn = false,
    this.path = const ['Online portal'],
  });

  final EsphomeLink? link;
  final String? hostnameHint;
  final String? grillLanHostname;
  final Future<void> Function()? onPortalAccountChanged;

  /// After a successful verified sign-in, return to the previous screen (e.g.
  /// Settings send-cook-data toggle).
  final bool popOnVerifiedSignIn;
  final List<String> path;

  @override
  State<PortalAccountScreen> createState() => _PortalAccountScreenState();
}

class _PortalAccountScreenState extends State<PortalAccountScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _api = PortalApi();

  String _hostname = '';
  String _status =
      'Sign in once. Cook at home uses Wi-Fi automatically. '
      'This account also links cloud history and future away-from-home access.';
  String _portalUrl = '';
  String _verificationUrl = '';
  bool _busy = false;
  bool _obscure = true;
  bool _initialLoadDone = false;
  bool _emailVerified = false;
  bool _sendCookData = true;
  String _savedEmail = '';
  bool? _grillCredsOnSmoker;
  PortalSignInAttempt? _lastSignInAttempt;
  bool _phoneHasMqttCreds = false;

  static String _displayPortalUrl(String? raw) {
    final fallback = PortalApi.defaultBase;
    final s = (raw ?? '').trim();
    if (s.isEmpty) return fallback;
    final uri = Uri.tryParse(s);
    if (uri == null || !uri.hasScheme) return s;
    return uri.replace(query: '', fragment: '').toString();
  }

  @override
  void initState() {
    super.initState();
    widget.link?.state.addListener(_onLinkState);
    _load();
  }

  void _onLinkState() {
    unawaited(_loadHostnameOnly());
  }

  Future<void> _loadHostnameOnly() async {
    final deviceId = await _resolveDeviceId();
    if (!mounted || deviceId == null) return;
    if (deviceId == _hostname) return;
    setState(() => _hostname = deviceId);
  }

  Future<String?> _resolveDeviceId() async {
    final host = widget.hostnameHint ?? await AppSetupStore.loadHost() ?? '';
    final prefs = await AppSetupStore.loadNetworkPrefs();
    final fromLink = widget.link?.state.value.lanHostname ?? '';
    final grill = fromLink.isNotEmpty
        ? fromLink
        : (widget.grillLanHostname ?? '');
    return LanHost.canonicalUnitHost(
      savedHost: host,
      mqttDeviceId: prefs['mqttId'],
      grillLanHostname: grill,
    );
  }

  Future<void> _recordSignInAttempt({
    required bool success,
    required String message,
  }) async {
    await AppSetupStore.savePortalSignInAttempt(
      success: success,
      message: message,
    );
    if (!mounted) return;
    setState(() {
      _lastSignInAttempt = PortalSignInAttempt(
        at: DateTime.now(),
        success: success,
        message: message,
      );
    });
  }

  Future<void> _load() async {
    final deviceId = await _resolveDeviceId();
    final email = await AppSetupStore.loadPortalEmail();
    final savedUrl = await AppSetupStore.loadPortalUrl();
    final verified = await AppSetupStore.loadEmailVerified();
    final sendCook = await AppSetupStore.loadSendCookData();
    final grillCredsPushed = deviceId == null || deviceId.isEmpty
        ? null
        : await AppSetupStore.loadGrillPortalCredsPushed(deviceId);
    final lastAttempt = await AppSetupStore.loadPortalSignInAttempt();
    final phoneMqtt = await AppSetupStore.phoneHasPortalMqttCreds();
    if (!mounted) return;
    setState(() {
      _emailVerified = verified;
      _sendCookData = sendCook;
      _savedEmail = email ?? '';
      _hostname = deviceId ?? '';
      if (!_initialLoadDone) {
        _initialLoadDone = true;
        if (_hostname.isEmpty) {
          _status =
              'Controller id unknown. Connect on home Wi-Fi first (not only by IP), '
              'or finish Bluetooth setup so we know this controller\'s LAN hostname.';
        } else if (_hostname.isNotEmpty) {
          if (savedUrl != null && savedUrl.isNotEmpty) {
            _portalUrl = _displayPortalUrl(savedUrl);
          }
          _status = _PortalConnectionStatus._portalHeadline(
            hostname: _hostname,
            email: email ?? '',
            emailVerified: verified,
            phoneHasMqttCreds: phoneMqtt,
          );
        }
      } else {
        if (deviceId != null && deviceId.isNotEmpty) {
          _hostname = deviceId;
        }
      }
      if (email != null && email.isNotEmpty) {
        _email.text = email;
      }
      DevPortalPrefill.applyTo(email: _email, password: _password);
      if (savedUrl != null && savedUrl.isNotEmpty) {
        _portalUrl = _displayPortalUrl(savedUrl);
      }
      if (grillCredsPushed != null) {
        _grillCredsOnSmoker = grillCredsPushed;
      }
      _lastSignInAttempt = lastAttempt;
      _phoneHasMqttCreds = phoneMqtt;
    });
    await widget.link?.refreshEmailVerifiedFromPortal();
    if (verified && sendCook) {
      widget.link?.schedulePortalVersionCheckIfReady(force: true);
    }
  }

  @override
  void dispose() {
    widget.link?.state.removeListener(_onLinkState);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted || message.trim().isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _status = 'Contacting portal…';
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        final msg = _friendlyPortalError(e);
        setState(() => _status = msg);
        _toast(msg);
        await _recordSignInAttempt(success: false, message: msg);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendlyPortalError(Object e) {
    if (e is TimeoutException) {
      return 'Portal request timed out. Check phone internet and try again.';
    }
    if (e is SocketException) {
      return 'Could not reach the portal (${e.message}). Check internet.';
    }
    if (e is PortalApiException) {
      if (e.statusCode == 400 && e.message.contains('Invalid 1-Pot hostname')) {
        final legacy = LanHost.legacyFourHexPortalId(_hostname);
        if (legacy != null) {
          return 'Portal does not recognize $_hostname yet (needs a 1-pot API '
              'deploy). Your account may still use $legacy — try sign in again; '
              'the app will retry with that id automatically.';
        }
        return 'Invalid controller id for the portal. Connect on Wi-Fi so the app '
            'reads the grill hostname, then try again.';
      }
      if (e.statusCode == 409) {
        return 'This controller ($_hostname) is linked to another portal account. '
            'Tap Link anyway below, or sign in with the original email.';
      }
      if (e.statusCode == 403 && e.message.toLowerCase().contains('transfer')) {
        return '${e.message} The portal server may need a newer deploy.';
      }
      return e.message;
    }
    return e.toString();
  }

  Future<void> _afterPortalCreds(
    Map<String, dynamic> creds, {
    required String email,
    required bool createdNew,
  }) async {
    final portalUrl = _displayPortalUrl(
      creds['portal_url']?.toString() ?? PortalApi.defaultBase,
    );
    await AppSetupStore.savePortalAccount(email: email, portalUrl: portalUrl);
    await PortalApi.persistSessionFromResponse(creds);
    unawaited(PushNotify.instance.register());
    final deviceId = creds['device_id']?.toString().trim() ??
        creds['mqtt_device_id']?.toString().trim() ??
        '';
    await AppSetupStore.saveNetworkPrefs(
      mqttBroker: creds['mqtt_broker']?.toString(),
      mqttPort: int.tryParse('${creds['mqtt_port'] ?? ''}'),
      mqttUser: creds['mqtt_username']?.toString(),
      mqttPass: creds['mqtt_password']?.toString(),
      mqttId: creds['mqtt_device_id']?.toString(),
      deviceId: deviceId.isNotEmpty ? deviceId : null,
    );
    await ControllerRegistry.instance.persistActiveToSlot();
    final verified = creds['email_verified'] == true;
    await AppSetupStore.saveEmailVerified(verified);
    widget.link?.noteEmailVerified(verified);
    if (verified && widget.link != null) {
      await widget.link!.setSendCookData(true);
    }
    await widget.onPortalAccountChanged?.call();
    if (!mounted) return;
    final verb = createdNew ? 'Account linked' : 'Signed in';
    final String headline;
    if (!verified) {
      headline = '$verb. Confirm your email, then sign in again.';
    } else {
      headline =
          '$verb on the portal. MQTT creds saved on this phone. '
          'Sending cloud creds to the controller in the background…';
    }
    final phoneOk = verified && await AppSetupStore.phoneHasPortalMqttCreds();
    await _recordSignInAttempt(success: phoneOk, message: headline);
    if (!mounted) return;
    if (widget.popOnVerifiedSignIn && verified) {
      if (verified && _hostname.isNotEmpty) {
        unawaited(_finishGrillPushAfterSignIn(creds));
      }
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _portalUrl = portalUrl;
      _emailVerified = verified;
      _sendCookData = verified;
      _savedEmail = email;
      _phoneHasMqttCreds = phoneOk;
      _status = headline;
    });
    if (verified) {
      widget.link?.schedulePortalVersionCheckIfReady(force: true);
    }
    if (verified && _hostname.isNotEmpty) {
      unawaited(_finishGrillPushAfterSignIn(creds));
    }
  }

  /// LAN-only quick push after portal API success (2CPU uses LAN MQTT in [EsphomeLink]).
  Future<void> _finishGrillPushAfterSignIn(Map<String, dynamic> creds) async {
    var grillOk = false;
    try {
      if (widget.link != null) {
        await widget.link!.ensureHomeControllerLive();
        await widget.link!.pushGrillPortalCloudCreds(
          creds,
          options: PortalSmokerPush.signInPush,
        );
      } else {
        await PortalSmokerPush.pushCloudMqttCreds(
          unitHost: _hostname,
          creds: creds,
          options: PortalSmokerPush.signInPush,
        );
      }
      grillOk = true;
    } catch (_) {
      grillOk = false;
    }
    if (_hostname.isNotEmpty) {
      await AppSetupStore.saveGrillPortalCredsPushed(_hostname, grillOk);
    }
    unawaited(widget.link?.refreshGrillCloudLinkState());
    if (!mounted) return;
    setState(() {
      _grillCredsOnSmoker = grillOk;
      _status = grillOk
          ? 'Signed in. Cloud creds sent to the controller.'
          : 'Signed in on the portal. Cloud upload to the controller is still '
              'pending—stay on home Wi‑Fi with the Control tab open; the app '
              'retries automatically.';
    });
    if (grillOk) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cloud creds sent to the controller.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<Map<String, dynamic>?> _savedPortalMqttCreds() async {
    final prefs = await AppSetupStore.loadNetworkPrefs();
    final broker = prefs['mqttBroker']?.trim() ?? '';
    final user = prefs['mqttUser']?.trim() ?? '';
    final pass = prefs['mqttPass'] ?? '';
    final deviceId = prefs['mqttId']?.trim() ?? '';
    if (broker.isEmpty || user.isEmpty || pass.isEmpty || deviceId.isEmpty) {
      return null;
    }
    final port = int.tryParse(prefs['mqttPort'] ?? '') ?? 8884;
    return {
      'mqtt_broker': broker,
      'mqtt_port': port,
      'mqtt_username': user,
      'mqtt_password': pass,
      'mqtt_device_id': deviceId,
    };
  }

  Future<void> _resendGrillCloudCreds() async {
    if (_hostname.isEmpty) {
      _toast('Controller id unknown. Connect on home Wi-Fi or BLE first.');
      return;
    }
    Map<String, dynamic>? creds;
    try {
      creds = await _api.fetchGrillCloudMqttCreds(_hostname);
    } catch (_) {
      creds = null;
    }
    creds ??= await _savedPortalMqttCreds();
    if (creds == null) {
      _toast('Sign in to the portal first so MQTT creds are saved on this phone.');
      return;
    }
    await _run(() async {
      setState(() => _status = 'Sending cloud creds to the controller…');
      if (widget.link != null) {
        await widget.link!.pushGrillPortalCloudCreds(creds!);
      } else {
        await PortalSmokerPush.pushCloudMqttCreds(
          unitHost: _hostname,
          creds: creds!,
        );
      }
      await AppSetupStore.saveGrillPortalCredsPushed(_hostname, true);
      unawaited(widget.link?.refreshGrillCloudLinkState());
      if (!mounted) return;
      setState(() {
        _grillCredsOnSmoker = true;
        _status =
            'Cloud creds sent to the controller. It may take a minute to show linked on home Wi-Fi.';
      });
      _toast('Creds sent to the controller.');
    });
  }

  Future<bool> _validatePortalForm() async {
    final email = _email.text.trim();
    final pass = _password.text;
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _status = 'Enter a valid email address.');
      return false;
    }
    if (pass.length < 8) {
      setState(() => _status = 'Password must be at least 8 characters.');
      return false;
    }
    if (!LanHost.looksLikeUnitHost(_hostname)) {
      setState(
        () => _status =
            'Controller id unknown. Connect on home Wi-Fi while the app is open, '
            'then return here (need the controller LAN hostname, not just an IP).',
      );
      return false;
    }
    return true;
  }

  Future<String?> _smokerAliasForPortalHost(String hostname) =>
      PortalSmokerAlias.forLanHostname(hostname);

  Future<void> _linkPortal({
    required bool createAccount,
    required bool forceRebind,
  }) async {
    if (!await _validatePortalForm()) return;
    final email = _email.text.trim();
    final pass = _password.text;
    final smokerAlias = await _smokerAliasForPortalHost(_hostname);
    final phone = await AppSetupStore.loadNotifyCellPhone();
    final creds = createAccount
        ? await _api.register(
            email: email,
            password: pass,
            hostname: _hostname,
            smokerAlias: smokerAlias,
            phone: phone,
            forceRebind: forceRebind,
          )
        : await _api.login(
            email: email,
            password: pass,
            hostname: _hostname,
            smokerAlias: smokerAlias,
            phone: phone,
            forceRebind: forceRebind,
          );
    if (creds['needs_verification'] == true) {
      await AppSetupStore.saveEmailVerified(false);
      if (!mounted) return;
      final mailed = creds['verification_email_sent'] == true;
      final verifyUrl = creds['verification_url']?.toString() ?? '';
      final pauseMsg = mailed
          ? 'Sign-in paused — confirm your email, then sign in again.'
          : 'Sign-in paused — email not verified yet.';
      await _recordSignInAttempt(success: false, message: pauseMsg);
      setState(() {
        if (verifyUrl.isNotEmpty) {
          _verificationUrl = verifyUrl;
          _status = mailed
              ? 'Email may be in Junk. Tap Open confirmation link below, '
                  'then sign in again.'
              : 'Tap Open confirmation link below, then sign in again.';
        } else {
          _verificationUrl = '';
          _status = mailed
              ? 'Check your email and confirm the account, then sign in again.'
              : 'Account saved. The server has no mail setup yet, so cook data stays off.';
        }
      });
      return;
    }
    final broker = creds['mqtt_broker']?.toString().trim() ?? '';
    final mqttDeviceId = creds['mqtt_device_id']?.toString().trim() ?? '';
    if (broker.isEmpty || mqttDeviceId.isEmpty) {
      await AppSetupStore.savePortalAccount(email: email);
      const incomplete =
          'Portal accepted your password but did not link this controller. '
          'Connect on home Wi-Fi and sign in again.';
      await _recordSignInAttempt(success: false, message: incomplete);
      if (!mounted) return;
      setState(() => _status = incomplete);
      _toast(incomplete);
      return;
    }
    setState(() => _verificationUrl = '');
    await AppSetupStore.saveEmailVerified(creds['email_verified'] == true);
    if (creds['_portal_legacy_hostname'] == true && mounted) {
      final bound = creds['device_id']?.toString() ?? '';
      _toast(
        bound.isNotEmpty
            ? 'Linked using portal id $bound (legacy 4-hex). Deploy the 1-pot API '
                'when you can so Live uses the full grill id.'
            : 'Linked using legacy portal controller id.',
      );
    }
    final appUser = creds['app_mqtt_username']?.toString() ?? '';
    final appPass = creds['app_mqtt_password']?.toString() ?? '';
    if (appUser.isNotEmpty && appPass.isNotEmpty) {
      await AppSetupStore.saveCloudAppCreds(
        username: appUser,
        password: appPass,
        deviceId: mqttDeviceId,
      );
    }
    await _afterPortalCreds(creds, email: email, createdNew: createAccount);
  }

  Future<void> _linkPortalWithRebindPrompt({
    required bool createAccount,
  }) async {
    if (!await _validatePortalForm()) return;
    if (mounted) {
      setState(() => _status = createAccount ? 'Creating account…' : 'Signing in…');
    }
    try {
      await _linkPortal(createAccount: createAccount, forceRebind: false);
    } on PortalApiException catch (e) {
      if (e.statusCode != 409 || !mounted) {
        final msg = _friendlyPortalError(e);
        setState(() => _status = msg);
        _toast(msg);
        await _recordSignInAttempt(success: false, message: msg);
        return;
      }
      final transfer = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Controller already linked'),
          content: Text(
            '$_hostname is on another portal account. Move it to '
            '${_email.text.trim()} and replace the old link?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Link anyway'),
            ),
          ],
        ),
      );
      if (transfer != true || !mounted) {
        final msg = _friendlyPortalError(e);
        setState(() => _status = msg);
        return;
      }
      final email = _email.text.trim();
      final exists = await _api.emailRegistered(email);
      await _linkPortal(createAccount: !exists, forceRebind: true);
    } catch (e) {
      if (!mounted) rethrow;
      final msg = _friendlyPortalError(e);
      setState(() => _status = msg);
      _toast(msg);
      rethrow;
    }
  }

  Future<void> _createAccount() async {
    await _run(() => _linkPortalWithRebindPrompt(createAccount: true));
  }

  Future<void> _signIn() async {
    await _run(() => _linkPortalWithRebindPrompt(createAccount: false));
  }

  bool _emailLooksValid(String email) {
    final at = email.indexOf('@');
    if (at <= 0 || email.contains(' ')) return false;
    final domain = email.substring(at + 1);
    return domain.contains('.') && !domain.startsWith('.') && !domain.endsWith('.');
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (!_emailLooksValid(email)) {
      setState(() => _status = 'Enter a valid email address.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Sending reset email...';
    });
    try {
      await _api.forgotPassword(email);
      if (!mounted) return;
      setState(() {
        _status =
            'Check your email for the reset link. After you set a new password, sign in here.';
      });
    } catch (e) {
      if (!mounted) return;
      final msg = _friendlyPortalError(e);
      setState(() => _status = msg);
      _toast(msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmOverrideLink() async {
    if (!await _validatePortalForm()) return;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Link anyway?'),
        content: Text(
          'Move $_hostname to ${_email.text.trim()} and replace the '
          'previous Online portal account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Link anyway'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      final email = _email.text.trim();
      final exists = await _api.emailRegistered(email);
      await _linkPortal(createAccount: !exists, forceRebind: true);
    });
  }

  Future<void> _openPortal() async {
    final uri = Uri.parse(
      _portalUrl.isEmpty ? PortalApi.defaultBase : _portalUrl,
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openVerificationUrl() async {
    final raw = _verificationUrl.trim();
    if (raw.isEmpty) return;
    final uri = Uri.parse(raw);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _copyPortal() async {
    final url = _portalUrl.isEmpty ? PortalApi.defaultBase : _portalUrl;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    setState(() => _status = 'Portal address copied.');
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
            if (widget.link != null) ...[
              _PortalConnectionStatus(
                link: widget.link!,
                savedEmail: _savedEmail,
                emailVerified: _emailVerified,
                sendCookData: _sendCookData,
                grillCredsOnSmoker: _grillCredsOnSmoker,
                phoneHasMqttCreds: _phoneHasMqttCreds,
                lastSignInAttempt: _lastSignInAttempt,
              ),
              if (_emailVerified && _sendCookData && _hostname.isNotEmpty) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _busy ? null : _resendGrillCloudCreds,
                  child: const Text('Send cloud creds to controller again'),
                ),
              ],
              const SizedBox(height: 12),
            ],
            CstSettingsSection(
              header: 'Account',
              footer:
                  'Email and password only. This controller is identified automatically.',
              children: [
                _field('Email', _email, keyboard: TextInputType.emailAddress),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(
                    controller: _password,
                    obscureText: _obscure,
                    autocorrect: false,
                    style: MoreUi.fieldTextStyle,
                    decoration: MoreUi.outlinedField(label: 'Password')
                        .copyWith(
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                  ),
                ),
              ],
            ),
            if (_hostname.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Controller: $_hostname', style: MoreUi.captionStyle),
              ),
            FilledButton(
              onPressed: _busy ? null : _signIn,
              child: _busy
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Sign in'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy ? null : _resetPassword,
              child: const Text('Reset password'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy ? null : _createAccount,
              child: const Text('Create account'),
            ),
            if (_verificationUrl.isNotEmpty) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _openVerificationUrl,
                child: const Text('Open confirmation link'),
              ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: _busy ? null : _confirmOverrideLink,
              child: const Text(
                'Link anyway (replace previous account)',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15),
              ),
            ),
            if (_portalUrl.isNotEmpty) ...[
              const SizedBox(height: 20),
              CstSettingsSection(
                header: 'Portal address',
                footer: 'Sign in on the web with the same email and password.',
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Address',
                          style: MoreUi.tileTitleStyle.copyWith(
                            color: MoreUi.text,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SelectableText(
                          _portalUrl,
                          style: MoreUi.tileSubtitleStyle.copyWith(
                            color: MoreUi.cyan,
                            fontSize: MoreUi.body,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              FilledButton(
                onPressed: _openPortal,
                child: const Text('Open portal'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _copyPortal,
                child: const Text('Copy address'),
              ),
            ],
          ],
        ),
    );
  }

}

class _PortalConnectionStatus extends StatelessWidget {
  const _PortalConnectionStatus({
    required this.link,
    required this.savedEmail,
    required this.emailVerified,
    required this.sendCookData,
    required this.grillCredsOnSmoker,
    required this.phoneHasMqttCreds,
    this.lastSignInAttempt,
  });

  final EsphomeLink link;
  final String savedEmail;
  final bool emailVerified;
  final bool sendCookData;
  final bool? grillCredsOnSmoker;
  final bool phoneHasMqttCreds;
  final PortalSignInAttempt? lastSignInAttempt;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DeviceState>(
      valueListenable: link.state,
      builder: (context, s, _) {
        final grillCloudUp = s.cloudConnected;
        final localLive = s.activePath == 'lan' || s.activePath == 'ble';
        final phoneCloudDetail = localLive
            ? 'Idle — phone uses Wi-Fi/BLE at home'
            : (s.portalCloudUp
                ? 'Connected (away-from-home status)'
                : 'Off or reconnecting');
        final grillCloudDetail = _grillCloudDetail(
          grillCloudUp: grillCloudUp,
          grillCredsOnSmoker: grillCredsOnSmoker,
          cooking: s.go,
        );
        final attempt = lastSignInAttempt;
        final phoneLinked = phoneHasMqttCreds && emailVerified;
        final phoneSignInDetail = _phoneSignInDetail(
          attempt: attempt,
          phoneLinked: phoneLinked,
          savedEmail: savedEmail,
        );
        final smokerPortalDetail = _smokerPortalSignInDetail(
          grillCredsOnSmoker: grillCredsOnSmoker,
          grillCloudUp: grillCloudUp,
        );
        return CstSettingsSection(
          header: 'Connection status',
          footer:
              'Phone sign-in is the portal API on this iPhone. Controller sign-in is cloud MQTT '
              'creds saved on the grill and its link to the portal broker.',
          children: [
            _row(
              'Phone portal sign-in',
              phoneSignInDetail,
              ok: attempt?.success ?? phoneLinked,
              pending: attempt == null && !phoneLinked,
            ),
            _row(
              'Phone portal linked',
              phoneLinked
                  ? 'Signed in — MQTT creds on this phone'
                  : (savedEmail.isNotEmpty
                      ? 'Not complete — sign in again after email confirm'
                      : 'Not signed in'),
              ok: phoneLinked,
              pending: savedEmail.isNotEmpty && !phoneLinked,
            ),
            _row(
              'Saved email',
              savedEmail.isEmpty ? 'None' : savedEmail,
              ok: savedEmail.isNotEmpty,
            ),
            _row(
              'Email confirmed',
              emailVerified ? 'Yes' : 'No — confirm email, then sign in again',
              ok: emailVerified,
            ),
            _row(
              'Cook data upload',
              sendCookData ? 'On' : 'Off (turn on in Settings or sign in again)',
              ok: sendCookData,
            ),
            _row(
              'Controller portal sign-in',
              smokerPortalDetail,
              ok: grillCredsOnSmoker == true && (grillCloudUp || localLive),
              pending: grillCredsOnSmoker != true,
            ),
            _row(
              'Grill cloud creds',
              grillCredsOnSmoker == null
                  ? 'Not recorded — tap Send cloud creds below or sign in again'
                  : (grillCredsOnSmoker! ? 'Saved on controller' : 'Not on controller yet'),
              ok: grillCredsOnSmoker == true,
              pending: grillCredsOnSmoker == null,
            ),
            _row(
              'Controller cloud upload',
              grillCloudDetail,
              ok: grillCloudUp,
              // Off with creds saved is idle, not a fault: the controller
              // uploads only in Heat or Smoke.
              pending: !grillCloudUp && (grillCredsOnSmoker != true || !s.go),
            ),
            _row(
              'Phone cloud feed',
              phoneCloudDetail,
              ok: s.portalCloudUp || localLive,
              pending: !localLive && !s.portalCloudUp,
            ),
          ],
        );
      },
    );
  }

  /// Banner under the path bar. Matches the connection rows.
  static String _portalHeadline({
    required String hostname,
    required String email,
    required bool emailVerified,
    required bool phoneHasMqttCreds,
  }) {
    final who = email.trim();
    if (emailVerified && phoneHasMqttCreds) {
      if (who.isEmpty) {
        return 'Controller $hostname. Signed in on this phone.';
      }
      return 'Controller $hostname. Signed in as $who.';
    }
    if (who.isNotEmpty && !emailVerified) {
      return 'Controller $hostname. Confirm $who, then sign in again.';
    }
    return 'Controller $hostname. Sign in or create an account below.';
  }

  /// Last button press when we have one. Otherwise the same fact as Phone portal linked.
  static String _phoneSignInDetail({
    required PortalSignInAttempt? attempt,
    required bool phoneLinked,
    required String savedEmail,
  }) {
    if (attempt != null) {
      final verb = attempt.success ? 'Success' : 'Failed';
      return '$verb — ${attempt.message} (${_formatSignInAgo(attempt.at)})';
    }
    if (phoneLinked) {
      return 'Signed in';
    }
    if (savedEmail.trim().isNotEmpty) {
      return 'Not complete — sign in again after email confirm';
    }
    return 'Not signed in';
  }

  static String _smokerPortalSignInDetail({
    required bool? grillCredsOnSmoker,
    required bool grillCloudUp,
  }) {
    if (grillCloudUp) {
      return 'Signed in — controller on cloud MQTT';
    }
    if (grillCredsOnSmoker == true) {
      return 'Creds on controller — cloud link opens in Heat or Smoke';
    }
    if (grillCredsOnSmoker == false) {
      return 'Failed — creds not saved on controller yet';
    }
    return 'Unknown — sign in on Wi-Fi/BLE or send creds again';
  }

  static String _grillCloudDetail({
    required bool grillCloudUp,
    required bool? grillCredsOnSmoker,
    required bool cooking,
  }) {
    if (grillCloudUp) return 'Linked (controller on cloud MQTT)';
    if (grillCredsOnSmoker != true) {
      return 'Not configured — send creds to the controller (Wi-Fi or BLE)';
    }
    if (!cooking) {
      return 'Idle — the controller uploads in Heat or Smoke';
    }
    return 'Not linked yet — wait a minute or send creds again';
  }

  static String _formatSignInAgo(DateTime at) {
    final sec = DateTime.now().difference(at).inSeconds;
    if (sec < 8) return 'just now';
    if (sec < 60) return '$sec s ago';
    return '${sec ~/ 60} min ago';
  }

  Widget _row(String title, String detail, {required bool ok, bool pending = false}) {
    final color = pending
        ? MoreUi.text.withValues(alpha: 0.65)
        : (ok ? MoreUi.cyan : const Color(0xFFF472B6));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(title, style: MoreUi.tileTitleStyle),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              detail,
              textAlign: TextAlign.end,
              style: MoreUi.tileSubtitleStyle.copyWith(color: color, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}

extension on _PortalAccountScreenState {
  Widget _field(
    String label,
    TextEditingController ctrl, {
    TextInputType? keyboard,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: ctrl,
        keyboardType: keyboard,
        autocorrect: false,
        style: MoreUi.fieldTextStyle,
        decoration: MoreUi.outlinedField(label: label),
      ),
    );
  }
}
