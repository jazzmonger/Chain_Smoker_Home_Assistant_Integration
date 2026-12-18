import 'dart:async';

/// A yes/no question the cook screen shows for the VPN command path.
class CommandPathPrompt {
  CommandPathPrompt({required this.kind, required this.message});

  /// `start_vpn` or `keep_trying`.
  final String kind;
  final String message;
  final Completer<bool> done = Completer<bool>();

  void answer(bool yes) {
    if (!done.isCompleted) done.complete(yes);
  }
}
