import 'package:flutter/material.dart';

import '../cook_theme.dart';

/// Shown when LAN connect to the saved controller fails for ~10 s.
Future<void> showInitializeSmokerDialog(
  BuildContext context, {
  required VoidCallback onInitialize,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => Dialog(
      backgroundColor: CookTheme.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: CookTheme.neon, width: 1.4),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Initialize new controller?',
              style: TextStyle(
                color: CookTheme.fg,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'This phone could not reach your controller on Wi-Fi. '
              'Set up a new controller over Bluetooth, or keep trying on the same network.',
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 14,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Keep trying'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onInitialize();
                    },
                    child: const Text('Initialize'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
