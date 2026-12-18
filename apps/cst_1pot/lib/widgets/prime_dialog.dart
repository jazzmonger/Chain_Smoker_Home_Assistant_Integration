import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_setup_store.dart';
import '../more_ui.dart';
import '../phone_text_scale.dart';

const int _primeCustomSentinel = -1;
const int _primeMinSeconds = 1;
const int _primeMaxSeconds = 600;

/// Prime fire box confirmation (Settings > Utilities). Returns seconds, or null.
Future<int?> showPrimeDurationDialog(BuildContext context) async {
  final customSeconds = await AppSetupStore.loadPrimeCustomSeconds();
  final picked = await showCupertinoModalPopup<int>(
    context: context,
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      return MediaQuery(
        data: PhoneTextScale.apply(mq),
        child: CupertinoTheme(
          data: const CupertinoThemeData(brightness: Brightness.dark),
          child: CupertinoActionSheet(
            title: const Text('Prime Fire Box'),
            message: const Text(
              'For an empty hopper: about 320 s of auger plus 30 s of '
              'pellets, 350 s typical.',
            ),
            actions: [
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, customSeconds),
                child: const Text('My smoker (set by Custom)'),
              ),
              for (final s in const [30, 90, 180])
                CupertinoActionSheetAction(
                  onPressed: () => Navigator.pop(ctx, s),
                  child: Text('$s seconds'),
                ),
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(ctx, _primeCustomSentinel),
                child: const Text('Custom seconds…'),
              ),
            ],
            cancelButton: CupertinoActionSheetAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ),
        ),
      );
    },
  );
  if (picked == null) return null;
  if (picked == _primeCustomSentinel) {
    if (!context.mounted) return null;
    return promptCustomPrimeSeconds(context, initial: customSeconds);
  }
  return picked;
}

Future<int?> promptCustomPrimeSeconds(
  BuildContext context, {
  int initial = AppSetupStore.primeCustomSecondsDefault,
}) async {
  final controller = TextEditingController(text: '$initial');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: MoreUi.card,
      title: const Text('Custom prime'),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: TextStyle(color: MoreUi.text, fontSize: 18),
        decoration: InputDecoration(
          hintText: '$_primeMinSeconds to $_primeMaxSeconds',
          hintStyle: TextStyle(color: MoreUi.muted),
          labelText: 'Seconds',
          labelStyle: TextStyle(color: MoreUi.muted),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: MoreUi.border),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: MoreUi.blue),
          ),
        ),
        onSubmitted: (_) => Navigator.pop(ctx, true),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Prime'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  final parsed = int.tryParse(controller.text.trim());
  if (parsed == null) return null;
  final seconds = parsed.clamp(_primeMinSeconds, _primeMaxSeconds).toInt();
  await AppSetupStore.savePrimeCustomSeconds(seconds);
  return seconds;
}
