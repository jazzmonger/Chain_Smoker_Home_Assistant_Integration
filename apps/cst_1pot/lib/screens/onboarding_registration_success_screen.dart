import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/onboarding/chain_smoker_logo.dart';
import '../automation_semantics.dart';
import '../widgets/onboarding/onboarding_theme.dart';
import '../widgets/onboarding/onboarding_widgets.dart';

/// Brief success state after portal sign-up, then returns to finish setup.
class OnboardingRegistrationSuccessScreen extends StatefulWidget {
  const OnboardingRegistrationSuccessScreen({
    super.key,
    required this.deviceName,
    this.emailConfirmationPending = false,
    this.autoContinueAfter = const Duration(milliseconds: 1500),
    this.pushNote,
    this.onDone,
  });

  final String deviceName;
  final bool emailConfirmationPending;
  final Duration autoContinueAfter;
  final String? pushNote;
  /// Side effect after the success timer; route still pops with `true` afterward.
  final VoidCallback? onDone;

  @override
  State<OnboardingRegistrationSuccessScreen> createState() =>
      _OnboardingRegistrationSuccessScreenState();
}

class _OnboardingRegistrationSuccessScreenState
    extends State<OnboardingRegistrationSuccessScreen> {
  Timer? _timer;
  bool _continued = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.autoContinueAfter, _continue);
  }

  void _continue() {
    if (_continued || !mounted) return;
    _continued = true;
    // Always pop this route with `true` so [Navigator.push<bool>] completes.
    // Optional [onDone] is for side effects only (must not pop or replace routes).
    widget.onDone?.call();
    Navigator.of(context).pop(true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = widget.emailConfirmationPending
        ? 'Account created for ${widget.deviceName}. Confirm your email, then sign in from Settings.'
        : widget.pushNote != null && widget.pushNote!.isNotEmpty
            ? '${widget.pushNote!}\n\nNext: join the controller to your Wi-Fi.'
            : 'Cloud settings are on ${widget.deviceName}. Next: join your Wi-Fi network.';

    return Semantics(
      button: true,
      label: AutomationSemantics.onboardingSuccessContinue,
      onTap: _continue,
      child: OnboardingScaffold(
        title: 'Registration Successful',
        subtitle: subtitle,
        subtitleStyle: OnboardingTheme.compactSubtitleStyle,
        body: const Center(
          child: ChainSmokerLogo(height: 130),
        ),
      ),
    );
  }
}
