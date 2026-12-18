import 'package:flutter/widgets.dart';

/// Optional dev shortcut for portal sign-in fields. Keep [enabled] false in repo.
abstract final class DevPortalPrefill {
  static const enabled = false;

  static const signInOnOpen = false;

  static void applyTo({
    required TextEditingController email,
    required TextEditingController password,
    TextEditingController? confirm,
    void Function(bool signInMode)? setSignInMode,
  }) {
    if (!enabled) return;
    if (setSignInMode != null && signInOnOpen) {
      setSignInMode(true);
    }
  }
}
