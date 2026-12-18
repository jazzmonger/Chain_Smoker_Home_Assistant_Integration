import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../more_ui.dart';
import '../phone_app_theme.dart';

/// Center value between +/- stepper buttons; tap to type a number.
Future<void> promptSettingsNumber(
  BuildContext context, {
  required String title,
  required String initialText,
  String? hint,
  required Future<void> Function(double value) onSubmit,
}) async {
  final controller = TextEditingController(text: initialText);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1C1C1E),
      title: Text(title, style: TextStyle(color: MoreUi.text)),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(
          signed: true,
          decimal: true,
        ),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'^-?\d*\.?\d*')),
        ],
        style: TextStyle(color: MoreUi.text, fontSize: 18),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: MoreUi.muted),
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
          child: const Text('Set'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final raw = controller.text.trim();
  if (raw.isEmpty || raw == '-' || raw == '.') return;
  final parsed = double.tryParse(raw);
  if (parsed == null) return;
  await onSubmit(parsed);
}

Widget settingsStepperCenter(
  BuildContext context, {
  required String text,
  required VoidCallback onTap,
}) {
  return Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          text,
          style: MoreUi.valueStyle.copyWith(color: MoreUi.text),
        ),
      ),
    ),
  );
}

/// +/- segment beside [settingsStepperCenter]; readable in light and dark themes.
Widget settingsStepperButton(
  BuildContext context,
  String label,
  VoidCallback onTap,
) {
  final minus = label.trim() == '-' || label.trim() == '\u2212';
  final isGlyph = minus || label.trim() == '+';
  final light = !PhoneAppTheme.instance.dark;
  final bg = light ? MoreUi.field : const Color(0xFF3A3A3C);
  final fg = MoreUi.text;
  return Material(
    color: bg,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 46,
        height: 32,
        child: Center(
          child: isGlyph
              ? Icon(minus ? Icons.remove : Icons.add, size: 20, color: fg)
              : Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
        ),
      ),
    ),
  );
}
