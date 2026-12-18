import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/onboarding/chain_smoker_logo.dart';
import '../widgets/onboarding/onboarding_ring_progress.dart';
import '../widgets/onboarding/onboarding_theme.dart';
import '../widgets/onboarding/onboarding_widgets.dart';

/// Spinner + logo while setup finishes.
/// [onWork] should return as soon as the controller is ready (no fixed wait).
class OnboardingCompletingScreen extends StatefulWidget {
  const OnboardingCompletingScreen({
    super.key,
    required this.onWork,
    this.subtitle = 'Connecting with server',
    this.maxOnScreenSeconds = 20,
    this.showSecondsCountdown = true,
    this.footerWhileWorking,
  });

  final Future<void> Function() onWork;
  final String subtitle;
  final int maxOnScreenSeconds;
  /// When false, footer uses [footerWhileWorking] instead of a seconds countdown.
  final bool showSecondsCountdown;
  final String? footerWhileWorking;

  @override
  State<OnboardingCompletingScreen> createState() => _OnboardingCompletingScreenState();
}

class _OnboardingCompletingScreenState extends State<OnboardingCompletingScreen> {
  late final DateTime _started;
  late int _remaining;
  Timer? _tick;
  String? _error;
  bool _workDone = false;
  bool _running = false;
  int _autoRetriesLeft = 2;

  static bool _isTransientBleDrop(String message) {
    final m = message.toLowerCase();
    /* A failed Wi-Fi join is already finished on the controller. Retry is the
       button, not another hidden pass through the same join. */
    if (m.contains('wi-fi join') || m.contains('could not join')) {
      return false;
    }
    return m.contains('not connected') ||
        m.contains('write_request_busy') ||
        m.contains('apple-code: 17') ||
        m.contains('insufficient');
  }

  @override
  void initState() {
    super.initState();
    _started = DateTime.now();
    _remaining = widget.maxOnScreenSeconds;
    if (widget.showSecondsCountdown) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final elapsed = DateTime.now().difference(_started).inSeconds;
        final left = widget.maxOnScreenSeconds - elapsed;
        setState(() => _remaining = left > 0 ? left : 0);
      });
    }
    unawaited(_run());
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      await widget.onWork();
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Bad state: ', '');
      if (_autoRetriesLeft > 0 && _isTransientBleDrop(msg)) {
        _autoRetriesLeft--;
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted) return;
        _running = false;
        return _run();
      }
      setState(() {
        _error = msg;
        _workDone = false;
      });
      _running = false;
      return;
    }
    if (!mounted) return;
    setState(() => _workDone = true);
    Navigator.of(context).pop(true);
  }

  void _retry() {
    if (_running) return;
    /* Return to caller so the controller can go back to Wi-Fi discovery
       instead of staying on Choose Wi-Fi while the same join is retried. */
    Navigator.of(context).pop(false);
  }

  String get _footerLine {
    if (_error != null) return '';
    if (!widget.showSecondsCountdown) {
      if (!_workDone) {
        return widget.footerWhileWorking ??
            'Waiting for the controller...';
      }
      return '';
    }
    if (_remaining > 0) {
      return '$_remaining seconds remaining';
    }
    if (!_workDone) {
      return 'Finishing on the controller...';
    }
    return 'Almost there...';
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OnboardingTheme.bg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const OnboardingUnitMacBar(),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  const Text(
                    'Completing Registration!',
                    textAlign: TextAlign.center,
                    style: OnboardingTheme.titleStyle,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: OnboardingTheme.subtitleStyle,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: SizedBox(
                  width: 220,
                  height: 220,
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      const OnboardingRingProgress(size: 220, stroke: 4),
                      const ChainSmokerLogo(height: 100),
                    ],
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: OnboardingTheme.error, fontSize: 14),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: OnboardingPillButton(
                  label: 'Retry',
                  enabled: !_running,
                  onPressed: _running ? null : _retry,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              _footerLine,
              textAlign: TextAlign.center,
              style: const TextStyle(color: OnboardingTheme.text, fontSize: 14),
            ),
            const SizedBox(height: 28),
          ],
        ),
      ),
    );
  }
}
