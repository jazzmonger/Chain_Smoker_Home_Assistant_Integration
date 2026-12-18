import 'package:flutter/material.dart';

import '../more_ui.dart';

/// Four-digit plain-text entry pad (panel parity).
class ChildproofPinPad extends StatelessWidget {
  const ChildproofPinPad({
    super.key,
    required this.digits,
    required this.onChanged,
    this.title = 'Enter 4-digit code',
  });

  final List<int> digits;
  final ValueChanged<List<int>> onChanged;
  final String title;

  static const double _keyMinHeight = 56;
  static const double _keyGap = 10;

  void _append(int d) {
    if (digits.length >= 4) return;
    onChanged([...digits, d]);
  }

  void _backspace() {
    if (digits.isEmpty) return;
    onChanged(digits.sublist(0, digits.length - 1));
  }

  String get _display {
    if (digits.isEmpty) return '----';
    final buf = StringBuffer();
    for (var i = 0; i < 4; i++) {
      buf.write(i < digits.length ? '${digits[i]}' : '-');
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: MoreUi.bodyStyle),
        const SizedBox(height: 8),
        Text(
          _display,
          style: MoreUi.pageTitleStyle.copyWith(
            color: MoreUi.cyan,
            letterSpacing: 4,
          ),
        ),
        const SizedBox(height: 16),
        for (final row in const [
          [1, 2, 3],
          [4, 5, 6],
          [7, 8, 9],
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: _keyGap),
            child: Row(
              children: [
                for (final d in row) ...[
                  Expanded(child: _Key(label: '$d', onTap: () => _append(d))),
                  if (d != row.last) const SizedBox(width: _keyGap),
                ],
              ],
            ),
          ),
        Row(
          children: [
            Expanded(child: _Key(label: 'Bksp', onTap: _backspace)),
            const SizedBox(width: _keyGap),
            Expanded(child: _Key(label: '0', onTap: () => _append(0))),
            const SizedBox(width: _keyGap),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MoreUi.card,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        splashColor: MoreUi.cyan.withValues(alpha: 0.2),
        highlightColor: MoreUi.cyan.withValues(alpha: 0.12),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(
            minHeight: ChildproofPinPad._keyMinHeight,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: MoreUi.bodyStyle.copyWith(fontSize: 18),
          ),
        ),
      ),
    );
  }
}

/// Modal flow: returns 4-digit pin as int, or null if cancelled.
Future<int?> showChildproofPinDialog(
  BuildContext context, {
  String title = 'Set childproof code',
}) async {
  return showDialog<int>(
    context: context,
    builder: (ctx) {
      var digits = <int>[];
      return StatefulBuilder(
        builder: (ctx, setState) {
          void onDigitsChanged(List<int> d) {
            setState(() => digits = d);
            if (d.length >= 4) {
              final pin = d[0] * 1000 + d[1] * 100 + d[2] * 10 + d[3];
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted) Navigator.of(ctx).pop(pin);
              });
            }
          }

          return AlertDialog(
            backgroundColor: MoreUi.card,
            title: Text(title, style: MoreUi.pageTitleStyle),
            content: ChildproofPinPad(
              title: 'Plain text (4 digits)',
              digits: digits,
              onChanged: onDigitsChanged,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      );
    },
  );
}
