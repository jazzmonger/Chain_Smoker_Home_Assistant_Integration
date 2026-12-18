import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../temp_units.dart';
import '../temps_series_look.dart';

/// Bar colors and the pill outline. Same list for both.
/// Named colors first, then greys.
const tempsSeriesColorChoices = <Color>[
  Color(0xFFF97316), // orange
  Color(0xFFEF4444), // red
  Color(0xFFF472B6), // pink
  Color(0xFF22C55E), // green
  Color(0xFFA78BFA), // purple
  Color(0xFFFAFAFA), // white
  Color(0xFF3B82F6), // blue
  Color(0xFFEAB308), // yellow
  Color(0xFF8B4513), // brown
  Color(0xFFD2B48C), // tan
  Color(0xFF111111), // black
  Color(0xFFD4D4D8), // light grey
  Color(0xFFA1A1AA), // grey
  Color(0xFF71717A), // dark grey
  Color(0xFF3F3F46), // darker grey
];

class TempsSeriesEditResult {
  const TempsSeriesEditResult({
    required this.reset,
    this.name = '',
    this.slots = const [null, null, null],
    this.graphColor,
    this.alertF,
    this.alertOn = false,
  });

  final bool reset;
  final String name;

  /// Fahrenheit. Null clears the alert.
  final double? alertF;

  /// Pill and editor switch. Off keeps [alertF] when it is set.
  final bool alertOn;

  /// Left, middle, right. Null is an open slot.
  final List<Color?> slots;

  List<Color> get colors => [for (final c in slots) if (c != null) c];

  /// Graph line and pill outline.
  final Color? graphColor;
}

/// Rename (probes), up to three bar colors, and the pill outline.
/// Chamber, Fire, and Set pass [allowRename] false.
Future<TempsSeriesEditResult?> showTempsSeriesEdit({
  required BuildContext context,
  required String title,
  required bool allowRename,
  required String name,
  required String hint,
  required List<Color?> slots,
  required Color graphColor,
  double? alertF,
  bool? alertOn,
  bool allowAlert = true,
  bool singleColor = false,
  bool unitsFahrenheit = true,
  int nameMaxLength = 10,
}) {
  return showDialog<TempsSeriesEditResult>(
    context: context,
    useRootNavigator: false,
    builder: (ctx) => _TempsSeriesEditDialog(
      title: title,
      allowRename: allowRename,
      name: name,
      hint: hint,
      slots: slots,
      graphColor: graphColor,
      alertF: alertF,
      alertOn: alertOn,
      allowAlert: allowAlert,
      singleColor: singleColor,
      unitsFahrenheit: unitsFahrenheit,
      nameMaxLength: nameMaxLength,
    ),
  );
}

class _TempsSeriesEditDialog extends StatefulWidget {
  const _TempsSeriesEditDialog({
    required this.title,
    required this.allowRename,
    required this.name,
    required this.hint,
    required this.slots,
    required this.graphColor,
    required this.alertF,
    required this.alertOn,
    required this.allowAlert,
    required this.singleColor,
    required this.unitsFahrenheit,
    required this.nameMaxLength,
  });

  final String title;
  final bool allowRename;
  final String name;
  final String hint;
  final List<Color?> slots;
  final Color graphColor;
  final double? alertF;
  final bool? alertOn;
  final bool allowAlert;

  /// One color for the graph line and the pill outline.
  final bool singleColor;
  final bool unitsFahrenheit;
  final int nameMaxLength;

  @override
  State<_TempsSeriesEditDialog> createState() => _TempsSeriesEditDialogState();
}

class _TempsSeriesEditDialogState extends State<_TempsSeriesEditDialog> {
  late final TextEditingController _field;
  late final TextEditingController _alert;
  late List<Color?> _slots;
  late Color _graph;
  late bool _alertOn;
  String? _alertError;

  /// Which band (left, middle, right) gets the next swatch tap.
  int _selectedBand = 0;

  @override
  void initState() {
    super.initState();
    final cap = widget.nameMaxLength;
    final shown = widget.name.length <= cap ? widget.name : widget.name.substring(0, cap);
    _field = TextEditingController(text: shown);
    final alert = widget.alertF;
    _alertOn = widget.alertOn ?? alert != null;
    _alert = TextEditingController(
      text: alert == null
          ? ''
          : TempUnits.displayFromF(alert, widget.unitsFahrenheit).round().toString(),
    );
    _slots = List<Color?>.filled(3, null);
    for (var i = 0; i < widget.slots.length && i < 3; i++) {
      _slots[i] = widget.slots[i];
    }
    _graph = widget.graphColor;
    if (widget.singleColor) {
      _slots = [_graph, _graph, _graph];
    }
  }

  void _setSingleColor(Color c) {
    setState(() {
      _graph = c;
      _slots = [c, c, c];
    });
  }

  @override
  void dispose() {
    _field.dispose();
    _alert.dispose();
    super.dispose();
  }

  double? _parsedAlert() {
    final raw = _alert.text.trim();
    if (raw.isEmpty) return null;
    return TempUnits.parseToF(raw, widget.unitsFahrenheit);
  }

  void _save() {
    if (!widget.allowAlert) {
      Navigator.pop(
        context,
        TempsSeriesEditResult(
          reset: false,
          name: _field.text,
          slots: List<Color?>.from(_slots),
          graphColor: _graph,
        ),
      );
      return;
    }
    final alert = _parsedAlert();
    final raw = _alert.text.trim();
    if (_alertOn && alert == null) {
      setState(() => _alertError = 'Enter a temperature.');
      return;
    }
    if (raw.isNotEmpty && alert == null) {
      setState(() => _alertError = 'Enter a temperature.');
      return;
    }
    if (alert != null && (alert < 0 || alert > 600)) {
      setState(() => _alertError = 'That temperature is out of range.');
      return;
    }
    Navigator.pop(
      context,
      TempsSeriesEditResult(
        reset: false,
        name: _field.text,
        slots: List<Color?>.from(_slots),
        graphColor: _graph,
        alertF: alert,
        alertOn: _alertOn && alert != null,
      ),
    );
  }

  List<Color> get _choices {
    final out = <Color>[...tempsSeriesColorChoices];
    for (final c in [..._slots.whereType<Color>(), _graph]) {
      if (!out.any((e) => tempsSeriesSameColor(e, c))) out.add(c);
    }
    return out;
  }

  void _onBandTap(int i) {
    setState(() {
      if (_selectedBand == i && _slots[i] != null) {
        _slots[i] = null;
        return;
      }
      _selectedBand = i;
    });
  }

  void _setBandColor(Color c) {
    setState(() => _slots[_selectedBand] = c);
  }

  Widget _slotBar() {
    return SizedBox(
      height: 28,
      width: double.infinity,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: GestureDetector(
                key: ValueKey<String>('temps-slot-$i'),
                onTap: () => _onBandTap(i),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _slots[i],
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: _selectedBand == i
                          ? const Color(0xFF3B82F6)
                          : (_slots[i] ?? CookTheme.muted),
                      width: _selectedBand == i ? 2.5 : 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _pill(String label, VoidCallback onTap) {
    return Material(
      color: CookTheme.card,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: CookTheme.muted),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: CookTheme.fg,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _swatches({
    required bool Function(Color c) selected,
    required void Function(Color c) onTap,
    required String keyPrefix,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final c in _choices)
          GestureDetector(
            key: ValueKey<String>('$keyPrefix-${tempsSeriesColorHex(c)}'),
            onTap: () => onTap(c),
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: c,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected(c) ? CookTheme.fg : CookTheme.muted,
                  width: selected(c) ? 3 : 1,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final unit = TempUnits.suffix(widget.unitsFahrenheit);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.singleColor) ...[
            Text(
              'Color',
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Graph line and pill outline.',
              style: TextStyle(color: CookTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            _swatches(
              keyPrefix: 'temps-single',
              selected: (c) => tempsSeriesSameColor(c, _graph),
              onTap: _setSingleColor,
            ),
          ] else ...[
            Text(
              'Set the color band(s) of your Probe',
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Tap a band, then tap a color. Tap the selected band again to clear.',
              style: TextStyle(color: CookTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            _slotBar(),
            const SizedBox(height: 8),
            _swatches(
              keyPrefix: 'temps-color',
              selected: (c) {
                final s = _slots[_selectedBand];
                return s != null && tempsSeriesSameColor(s, c);
              },
              onTap: _setBandColor,
            ),
            const SizedBox(height: 14),
            Text(
              'Pill',
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Outline and graph line.',
              style: TextStyle(color: CookTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            _swatches(
              keyPrefix: 'temps-graph',
              selected: (c) => tempsSeriesSameColor(c, _graph),
              onTap: (c) => setState(() => _graph = c),
            ),
          ],
          if (widget.allowAlert) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Alert at',
                    style: TextStyle(
                      color: CookTheme.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                CupertinoSwitch(
                  key: const ValueKey<String>('temps-alert-switch'),
                  value: _alertOn,
                  activeTrackColor: const Color(0xFF3B82F6),
                  onChanged: (on) => setState(() {
                    _alertOn = on;
                    _alertError = null;
                  }),
                ),
              ],
            ),
            Text(
              'Notify when this reading reaches the temperature.',
              style: TextStyle(color: CookTheme.muted, fontSize: 12),
            ),
            if (_alertOn)
              TextField(
                key: const ValueKey<String>('temps-alert'),
                controller: _alert,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  hintText: 'Temperature',
                  suffixText: unit,
                  errorText: _alertError,
                ),
                onChanged: (_) {
                  if (_alertError != null) setState(() => _alertError = null);
                },
              ),
          ],
          if (widget.allowRename) ...[
            const SizedBox(height: 14),
            Text(
              'Name',
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextField(
              controller: _field,
              maxLength: widget.nameMaxLength,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(hintText: widget.hint),
            ),
          ],
        ],
      ),
      actions: [
        Row(
          children: [
            Expanded(child: _pill('Reset', () {
              Navigator.pop(
                context,
                const TempsSeriesEditResult(reset: true),
              );
            })),
            const SizedBox(width: 8),
            Expanded(child: _pill('Cancel', () => Navigator.pop(context))),
            const SizedBox(width: 8),
            Expanded(child: _pill('Save', _save)),
          ],
        ),
      ],
    );
  }
}
