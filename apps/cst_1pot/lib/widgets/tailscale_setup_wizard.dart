import 'dart:async';

import 'package:flutter/material.dart';

import '../more_ui.dart';
import 'cst_settings_list.dart';

/// Guided Tailscale onboarding under Settings -> Remote access.
class TailscaleSetupWizard extends StatelessWidget {
  const TailscaleSetupWizard({
    super.key,
    required this.step,
    required this.onStepChanged,
    required this.bleConnected,
    required this.busy,
    required this.oauthReady,
    required this.phoneVpnUp,
    required this.grillTailnetIp,
    required this.grillKeyController,
    required this.phoneKeyController,
    required this.onOpenTailscaleStart,
    required this.onOpenAuthKeys,
    required this.onPairBluetooth,
    required this.onSendGrillKey,
    required this.onSignInWithTailscale,
    required this.onJoinPhoneWithManualKey,
    required this.phoneKeyPanel,
    this.phoneJoinInProgress = false,
  });

  static const int stepCount = 5;

  final int step;
  final ValueChanged<int> onStepChanged;
  final bool bleConnected;
  final bool busy;
  final bool oauthReady;
  final bool phoneVpnUp;
  final String? grillTailnetIp;
  final TextEditingController grillKeyController;
  final TextEditingController phoneKeyController;
  final VoidCallback onOpenTailscaleStart;
  final VoidCallback onOpenAuthKeys;
  final VoidCallback onPairBluetooth;
  final Future<bool> Function() onSendGrillKey;
  final Future<void> Function() onSignInWithTailscale;
  final Future<void> Function() onJoinPhoneWithManualKey;
  final Widget Function() phoneKeyPanel;
  final bool phoneJoinInProgress;

  @override
  Widget build(BuildContext context) {
    final clamped = step.clamp(0, stepCount);
    final done = clamped >= stepCount;
    return CstSettingsSection(
      header: done ? 'Tailscale setup complete' : 'Tailscale setup',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Text(
            done
                ? 'Grill and phone can use your tailnet when away from home Wi-Fi.'
                : 'Step ${clamped + 1} of $stepCount',
            style: MoreUi.captionStyle,
          ),
        ),
        if (!done) _stepBody(clamped),
        if (done) _doneBody(),
        if (!done && clamped > 0)
          _textButton(
            label: 'Back',
            onTap: busy ? null : () => onStepChanged(clamped - 1),
          ),
        if (!done)
          _primaryButton(
            label: _primaryLabel(clamped),
            onTap: busy ? null : () => _primaryAction(context, clamped),
          ),
        if (!done && clamped < stepCount - 1)
          _textButton(
            label: 'Skip this step',
            onTap: busy ? null : () => onStepChanged(clamped + 1),
          ),
        if (done)
          _textButton(
            label: 'Run setup again',
            onTap: busy ? null : () => onStepChanged(0),
          ),
      ],
    );
  }

  Widget _stepBody(int s) {
    switch (s) {
      case 0:
        return _copyBlock(
          'Create a free Tailscale account (or sign in). '
          'Each grill uses your personal tailnet, not a shared CST network.',
          children: [
            _outlineButton(
              label: 'Open Tailscale sign-in',
              onTap: busy ? null : onOpenTailscaleStart,
            ),
          ],
        );
      case 1:
        return _copyBlock(
          'In the Tailscale admin, create a one-time auth key for the controller. '
          'Enable One-time key. Paste it below.',
          children: [
            _outlineButton(
              label: 'Open Keys page',
              onTap: busy ? null : onOpenAuthKeys,
            ),
            const SizedBox(height: 10),
            _keyField(grillKeyController, 'Grill one-time key'),
          ],
        );
      case 2:
        return _copyBlock(
          bleConnected
              ? 'Bluetooth is connected to the grill.'
              : 'Stand next to the controller and pair Bluetooth so we can send the key.',
          children: [
            _outlineButton(
              label: bleConnected ? 'Bluetooth connected' : 'Pair Bluetooth',
              onTap: busy || bleConnected ? null : onPairBluetooth,
            ),
          ],
        );
      case 3:
        return _copyBlock(
          grillTailnetIp != null
              ? 'Grill reported tailnet IP $grillTailnetIp.'
              : 'Send the grill key over Bluetooth. The grill needs the IDF VPN firmware.',
          children: [
            if (grillTailnetIp == null) ...[
              _keyField(grillKeyController, 'Grill one-time key'),
              const SizedBox(height: 8),
            ],
            _outlineButton(
              label: bleConnected
                  ? 'Send key to grill'
                  : 'Connect BLE and send key',
              onTap: busy
                  ? null
                  : () async {
                      await onSendGrillKey();
                    },
            ),
          ],
        );
      case 4:
        return _copyBlock(
          oauthReady
              ? 'Join this iPhone to the same tailnet for away-from-home MQTT.'
              : 'Create a second one-time key for this iPhone, or use Sign in if available.',
          children: [
            if (oauthReady) ...[
              _outlineButton(
                label: 'Sign in with Tailscale (phone key)',
                onTap: busy || phoneJoinInProgress
                    ? null
                    : () => unawaited(onSignInWithTailscale()),
              ),
              const SizedBox(height: 8),
            ],
            phoneKeyPanel(),
            if (phoneVpnUp) ...[
              const SizedBox(height: 8),
              Text(
                'Phone VPN is up.',
                style: MoreUi.captionStyle.copyWith(color: MoreUi.cyan),
              ),
            ],
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _doneBody() {
    final grill = grillTailnetIp != null ? 'Grill $grillTailnetIp. ' : '';
    final phone = phoneVpnUp ? 'Phone VPN up.' : 'Phone VPN down.';
    return _copyBlock('$grill$phone');
  }

  String _primaryLabel(int s) {
    switch (s) {
      case 0:
        return 'I signed in - next';
      case 1:
        return 'Key ready - next';
      case 2:
        return bleConnected ? 'Next' : 'Continue anyway';
      case 3:
        return grillTailnetIp != null ? 'Next' : 'Send key, then continue';
      case 4:
        return phoneVpnUp ? 'Finish' : 'Finish setup';
      default:
        return 'Next';
    }
  }

  Future<void> _primaryAction(BuildContext context, int s) async {
    switch (s) {
      case 3:
        if (grillTailnetIp == null) {
          final ok = await onSendGrillKey();
          if (!context.mounted) return;
          if (!ok) return;
        }
        onStepChanged(s + 1);
        return;
      case 4:
        if (!phoneVpnUp) {
          await onJoinPhoneWithManualKey();
        }
        if (!context.mounted) return;
        onStepChanged(stepCount);
        return;
      default:
        onStepChanged(s + 1);
    }
  }

  Widget _copyBlock(String text, {List<Widget> children = const []}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(text, style: MoreUi.tileSubtitleStyle.copyWith(color: MoreUi.text)),
          if (children.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...children,
          ],
        ],
      ),
    );
  }

  Widget _keyField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      enabled: !busy,
      autocorrect: false,
      obscureText: true,
      style: MoreUi.fieldTextStyle,
      decoration: MoreUi.outlinedField(
        label: label,
        hint: 'tskey-auth-...',
      ),
    );
  }

  Widget _primaryButton({required String label, required VoidCallback? onTap}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: MoreUi.blue,
          foregroundColor: MoreUi.text,
          minimumSize: const Size.fromHeight(44),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _outlineButton({required String label, required VoidCallback? onTap}) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: MoreUi.blue,
        side: BorderSide.none,
        backgroundColor: MoreUi.field,
        minimumSize: const Size.fromHeight(44),
      ),
      child: Text(label),
    );
  }

  Widget _textButton({required String label, required VoidCallback? onTap}) {
    return TextButton(
      onPressed: onTap,
      child: Text(label, style: TextStyle(color: MoreUi.muted)),
    );
  }
}
