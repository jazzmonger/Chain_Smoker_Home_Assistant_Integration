import 'dart:async';

import 'package:flutter/material.dart';

import '../app_setup_store.dart';
import '../automation_semantics.dart';
import '../ble/ble_provision_client.dart';
import '../lan_host.dart';
import '../portal_smoker_push.dart';
import '../onboarding_step.dart';
import '../dev_portal_prefill.dart';
import '../portal_api.dart';
import '../portal_smoker_alias.dart';
import '../push_notify.dart';
import '../widgets/onboarding/onboarding_theme.dart';
import '../widgets/onboarding/onboarding_widgets.dart';
import 'onboarding_registration_success_screen.dart';

/// Online portal sign-up during first-run (email + password + confirm).
class OnboardingPortalRegisterScreen extends StatefulWidget {
  const OnboardingPortalRegisterScreen({
    super.key,
    required this.hostname,
    required this.onFinished,
    this.bleClient,
    this.continueToWifiOnSuccess = false,
  });

  final String hostname;
  final VoidCallback onFinished;

  /// Shared BLE session from [BleSetupScreen] (stay connected for Wi-Fi after this).
  final BleProvisionClient? bleClient;

  /// When true, success returns to setup for Wi-Fi APPLY instead of finishing onboarding.
  final bool continueToWifiOnSuccess;

  @override
  State<OnboardingPortalRegisterScreen> createState() =>
      _OnboardingPortalRegisterScreenState();
}

class _OnboardingPortalRegisterScreenState extends State<OnboardingPortalRegisterScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _api = PortalApi();
  late final BleProvisionClient _ble;
  late final bool _ownsBle;

  bool _busy = false;
  /// After VPS login: pushing MQTT creds over BLE.
  bool _sendingToController = false;
  bool _signInMode = false;
  bool _obscurePass = true;
  bool _obscureConfirm = true;
  String? _error;
  String? _notice;
  void Function(String step)? _prevStep;
  var _leftForRename = false;

  @override
  void initState() {
    super.initState();
    _ownsBle = widget.bleClient == null;
    _ble = widget.bleClient ?? BleProvisionClient.claimForSetup();
    _prevStep = _ble.onControllerStep;
    _ble.onControllerStep = (step) {
      _prevStep?.call(step);
      if (!mounted || _leftForRename || _busy) return;
      if (step == PanelSetupStep.waitingForName) {
        _leftForRename = true;
        Navigator.of(context).pop('rename');
      }
    };
    DevPortalPrefill.applyTo(
      email: _email,
      password: _password,
      confirm: _confirm,
      setSignInMode: (v) => _signInMode = v,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_syncPanelPortalStep());
    });
  }

  Future<void> _syncPanelPortalStep() async {
    if (!_ble.isConnected) return;
    try {
      await _ble.sendCfg('SETUP_STEP', PanelSetupStep.onlineAccount);
    } catch (_) {}
  }

  @override
  void dispose() {
    _ble.onControllerStep = _prevStep;
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    if (_ownsBle) {
      unawaited(_ble.releaseFromSetup());
    }
    super.dispose();
  }

  Future<void> _showSuccess({
    required String alias,
    required bool emailPending,
    String? pushNote,
  }) async {
    final continued = await Navigator.of(context).push<bool>(
      onboardingPageRoute<bool>(
        OnboardingRegistrationSuccessScreen(
          deviceName: alias,
          emailConfirmationPending: emailPending,
          pushNote: pushNote,
        ),
      ),
    );
    if (!mounted || continued != true) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    _finishAfterRegistrationSuccess();
  }

  /// Close portal register and hand off to [BleSetupScreen] or [onFinished].
  void _finishAfterRegistrationSuccess() {
    if (!mounted) return;
    if (widget.continueToWifiOnSuccess) {
      // Let the success route finish popping before we pop this screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pop(true);
      });
      return;
    }
    widget.onFinished();
  }

  Future<bool> _controllerSavedOnlineAccount() async {
    if (!_ble.isConnected) {
      try {
        await _ble.ensureProvisionConnection(timeout: const Duration(seconds: 10));
      } catch (_) {
        return _ble.controllerStep == PanelSetupStep.onlineAccessSaved;
      }
    }
    return _ble.acknowledgeStep(
      PanelSetupStep.onlineAccessSaved,
      timeout: const Duration(seconds: 8),
    );
  }

  void _stillWaitingOnController() {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _sendingToController = false;
      _error =
          'Could not confirm cloud settings on the controller. Stay next to it over Bluetooth and tap Sign in again.';
    });
  }

  bool _validate({required bool signIn}) {
    final email = _email.text.trim();
    final pass = _password.text;
    if (!_emailLooksValid(email)) {
      _error = 'Enter a valid email address.';
      return false;
    }
    if (pass.length < 8) {
      _error = 'Password must be at least 8 characters.';
      return false;
    }
    if (!signIn) {
      if (pass != _confirm.text) {
        _error = 'Passwords do not match.';
        return false;
      }
    }
    if (!LanHost.looksLikeUnitHost(widget.hostname)) {
      _error = 'Controller address missing. Pair again from the prior step.';
      return false;
    }
    _error = null;
    return true;
  }

  Future<void> _applyPortalCreds({
    required Map<String, dynamic> creds,
    required String email,
    required String alias,
  }) async {
    if (creds['needs_verification'] == true) {
      await AppSetupStore.savePortalAccount(email: email);
      await AppSetupStore.saveEmailVerified(false);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error =
            'Confirm your email, then sign in. The controller is still waiting for the online account step.';
      });
      return;
    }
    await AppSetupStore.saveEmailVerified(creds['email_verified'] == true);
    await PortalApi.persistSessionFromResponse(creds);
    unawaited(PushNotify.instance.register());
    await AppSetupStore.savePortalAccount(email: email);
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
    final appUser = creds['app_mqtt_username']?.toString() ?? '';
    final appPass = creds['app_mqtt_password']?.toString() ?? '';
    if (appUser.isNotEmpty && appPass.isNotEmpty) {
      await AppSetupStore.saveCloudAppCreds(
        username: appUser,
        password: appPass,
        deviceId: deviceId.isNotEmpty ? deviceId : null,
      );
    }

    if (mounted) {
      setState(() => _sendingToController = true);
    }
    var grillPushOk = false;
    try {
      await PortalSmokerPush.pushCloudMqttCreds(
        unitHost: widget.hostname,
        creds: creds,
        ble: _ble,
        options: PortalSmokerPush.onboardingPreWifiPush,
        bleAlreadyConnected: !_ownsBle,
      );
      grillPushOk = true;
    } catch (_) {
      await AppSetupStore.saveGrillPortalCredsPushed(widget.hostname, false);
      if (mounted) setState(() => _sendingToController = false);
      _stillWaitingOnController();
      return;
    }
    await AppSetupStore.saveGrillPortalCredsPushed(widget.hostname, grillPushOk);
    if (mounted) setState(() => _sendingToController = false);
    var panelOk = await _controllerSavedOnlineAccount();
    if (!panelOk &&
        _ble.controllerStep == PanelSetupStep.onlineAccessSaved) {
      panelOk = true;
    }
    if (!panelOk) {
      panelOk = await _ble.acknowledgeStep(
        PanelSetupStep.onlineAccessSaved,
        timeout: const Duration(seconds: 8),
      );
    }
    if (!panelOk) {
      _stillWaitingOnController();
      return;
    }

    if (!mounted) return;
    await _showSuccess(
      alias: alias,
      emailPending: false,
    );
  }

  Future<void> _linkPortal({
    required bool createAccount,
    required bool forceRebind,
  }) async {
    final email = _email.text.trim();
    final pass = _password.text;
    final alias = await PortalSmokerAlias.forPortalBind(widget.hostname);
    final host = LanHost.stripLocalSuffix(widget.hostname);
    final phone = await AppSetupStore.loadNotifyCellPhone();
    final creds = createAccount
        ? await _api.register(
            email: email,
            password: pass,
            hostname: host,
            smokerAlias: alias,
            phone: phone,
            forceRebind: forceRebind,
          )
        : await _api.login(
            email: email,
            password: pass,
            hostname: host,
            smokerAlias: alias,
            phone: phone,
            forceRebind: forceRebind,
          );
    await _applyPortalCreds(creds: creds, email: email, alias: alias);
  }

  Future<void> _submit() async {
    final signIn = _signInMode;
    if (!_validate(signIn: signIn)) {
      setState(() {});
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _linkPortal(createAccount: !signIn, forceRebind: false);
    } on PortalApiException catch (e) {
      if (e.statusCode == 409 && mounted) {
        final email = _email.text.trim();
        final transfer = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: OnboardingTheme.card,
            title: const Text(
              'Controller already linked',
              style: TextStyle(color: OnboardingTheme.text),
            ),
            content: Text(
              '${widget.hostname} is on another portal account. Move it to '
              '$email and replace the old link?',
              style: OnboardingTheme.subtitleStyle,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel', style: OnboardingTheme.linkStyle),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Link anyway', style: OnboardingTheme.linkStyle),
              ),
            ],
          ),
        );
        if (transfer == true && mounted) {
          try {
            final exists = await _api.emailRegistered(email);
            await _linkPortal(createAccount: !exists, forceRebind: true);
            return;
          } on PortalApiException catch (e2) {
            if (!mounted) return;
            setState(() {
              _busy = false;
              _error = e2.message;
            });
            return;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Bad state: ', '');
      });
    }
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
      setState(() {
        _error = 'Enter a valid email address.';
        _notice = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _api.forgotPassword(email);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _signInMode = true;
        _notice =
            'Check your email for the reset link. After you set a new password, sign in here to continue controller setup.';
      });
    } on PortalApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  void _setSignInMode(bool signIn) {
    if (_signInMode == signIn) return;
    setState(() {
      _signInMode = signIn;
      _error = null;
      _notice = null;
      _confirm.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return OnboardingScaffold(
      resizeForKeyboard: true,
      title: 'Online portal',
      subtitle: _signInMode
          ? 'Sign in to link this controller. Cloud MQTT creds go to the controller over Bluetooth next.'
          : 'Create an account, then the app sends cloud MQTT settings to the controller before Wi-Fi.',
      subtitleStyle: OnboardingTheme.compactSubtitleStyle,
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
              decoration: OnboardingTheme.fieldDecoration(hint: 'Email address'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              obscureText: _obscurePass,
              autocorrect: false,
              style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
              decoration: OnboardingTheme.fieldDecoration(
                hint: 'Password',
                suffix: IconButton(
                  icon: Icon(
                    _obscurePass ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    color: OnboardingTheme.muted,
                  ),
                  onPressed: () => setState(() => _obscurePass = !_obscurePass),
                ),
              ),
            ),
            if (!_signInMode) ...[
              const SizedBox(height: 14),
              TextField(
                controller: _confirm,
                obscureText: _obscureConfirm,
                autocorrect: false,
                style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
                decoration: OnboardingTheme.fieldDecoration(
                  hint: 'Confirm password',
                  suffix: IconButton(
                    icon: Icon(
                      _obscureConfirm ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                      color: OnboardingTheme.muted,
                    ),
                    onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: OnboardingTheme.error, fontSize: 12),
              ),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Text(
                _notice!,
                style: const TextStyle(color: OnboardingTheme.muted, fontSize: 12),
              ),
            ],
            const SizedBox(height: 20),
            OnboardingPillButton(
              compact: true,
              semanticsLabel: AutomationSemantics.onboardingPortalSubmit,
              label: _busy
                  ? (_sendingToController
                      ? 'Sending to controller...'
                      : (_signInMode ? 'Signing in...' : 'Creating account...'))
                  : (_signInMode ? 'Sign in' : 'Create account'),
              enabled: !_busy,
              onPressed: _busy ? null : () => unawaited(_submit()),
            ),
            const SizedBox(height: 10),
            OnboardingPillButton(
              compact: true,
              semanticsLabel: AutomationSemantics.onboardingPortalSignIn,
              label: _signInMode ? 'Create new account' : 'Log into existing account',
              enabled: !_busy,
              onPressed: _busy ? null : () => _setSignInMode(!_signInMode),
            ),
            const SizedBox(height: 10),
            OnboardingPillButton(
              compact: true,
              semanticsLabel: AutomationSemantics.onboardingPortalReset,
              label: 'Reset password',
              enabled: !_busy,
              onPressed: _busy ? null : () => unawaited(_resetPassword()),
            ),
            const SizedBox(height: 10),
            OnboardingPillButton(
              compact: true,
              label: 'Skip for now',
              enabled: !_busy,
              onPressed: _busy ? null : () => Navigator.of(context).pop('skip'),
            ),
          ],
        ),
      ),
    );
  }
}
