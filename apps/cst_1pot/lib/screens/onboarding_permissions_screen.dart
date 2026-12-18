import 'dart:async';

import 'package:flutter/material.dart';

import '../onboarding_permissions.dart';
import '../widgets/onboarding/onboarding_theme.dart';
import '../widgets/onboarding/onboarding_widgets.dart';

/// Cielo-style permissions primer before BLE scan.
class OnboardingPermissionsScreen extends StatefulWidget {
  const OnboardingPermissionsScreen({
    super.key,
    required this.onGranted,
  });

  final VoidCallback onGranted;

  @override
  State<OnboardingPermissionsScreen> createState() => _OnboardingPermissionsScreenState();
}

class _OnboardingPermissionsScreenState extends State<OnboardingPermissionsScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _continue() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await requestOnboardingPermissions();
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _error = err;
      });
      return;
    }
    widget.onGranted();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_continue());
    });
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingScaffold(
      title: 'Allow Required Permissions',
      subtitle:
          'Please allow following permissions to smoothly configure your device. '
          '(You may disable these permissions later)',
      body: Column(
        children: [
          const SizedBox(height: 20),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: OnboardingTheme.card,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Column(
              children: [
                _PermissionRow(
                  icon: Icons.bluetooth,
                  title: 'Bluetooth',
                  detail: 'needed to connect to your device',
                ),
                Divider(height: 1, color: OnboardingTheme.cardBorder),
                _PermissionRow(
                  icon: Icons.near_me_outlined,
                  title: 'Location',
                  detail: 'required to discover your device',
                ),
                Divider(height: 1, color: OnboardingTheme.cardBorder),
                _PermissionRow(
                  icon: Icons.wifi,
                  title: 'Local Network',
                  detail: 'find the controller on your home Wi-Fi (iOS will ask)',
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: OnboardingTheme.error, fontSize: 13),
              ),
            ),
          ],
        ],
      ),
      bottom: _error != null
          ? Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: OnboardingPillButton(
                label: _busy ? 'Please wait...' : 'Try again',
                enabled: !_busy,
                onPressed: _busy ? null : () => unawaited(_continue()),
              ),
            )
          : null,
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
              color: OnboardingTheme.accent,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: OnboardingTheme.text, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: OnboardingTheme.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(detail, style: OnboardingTheme.subtitleStyle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
