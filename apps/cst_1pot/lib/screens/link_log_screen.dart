import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../link_trace.dart';
import '../more_ui.dart';
import '../widgets/cst_settings_list.dart';

/// Settings window for MQTT messages and Bluetooth events.
class LinkLogScreen extends StatefulWidget {
  const LinkLogScreen({super.key, this.path = const ['Link log']});

  final List<String> path;

  @override
  State<LinkLogScreen> createState() => _LinkLogScreenState();
}

class _LinkLogScreenState extends State<LinkLogScreen> {
  var _paused = false;
  var _filter = 'All';

  @override
  void initState() {
    super.initState();
    LinkTrace.instance.addListener(_onLog);
  }

  @override
  void dispose() {
    LinkTrace.instance.removeListener(_onLog);
    super.dispose();
  }

  void _onLog() {
    if (!mounted || _paused) return;
    setState(() {});
  }

  List<LinkLogLine> _visible() {
    final lines = LinkTrace.instance.lines;
    if (_filter == 'All') return lines;
    return lines.where((line) => line.source == _filter).toList();
  }

  static String _lineText(LinkLogLine line) => line.source == 'CMD'
      ? '${line.time} ${line.message}'
      : '${line.time}  ${line.source}  ${line.message}';

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Copied $what'),
          duration: const Duration(seconds: 1),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final lines = _visible();
    return GxSettingsScaffold(
      path: widget.path,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: lines.isEmpty
                    ? null
                    : () => _copy(
                          lines.map(_lineText).join('\n'),
                          '${lines.length} line${lines.length == 1 ? '' : 's'}',
                        ),
                child: const Text('Copy'),
              ),
              TextButton(
                onPressed: () {
                  setState(() => _paused = !_paused);
                  if (!_paused) setState(() {});
                },
                child: Text(_paused ? 'Resume' : 'Pause'),
              ),
              TextButton(
                onPressed: LinkTrace.instance.lines.isEmpty
                    ? null
                    : LinkTrace.instance.clear,
                child: const Text('Clear'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final name in const [
                  'All',
                  'CMD',
                  'ENROLL',
                  'PATH',
                  'MQTT',
                  'CLOUD',
                  'BLE',
                  'VPN',
                ])
                  ChoiceChip(
                    label: Text(name == 'CLOUD' ? 'Cloud' : name),
                    selected: _filter == name,
                    onSelected: (_) => setState(() => _filter = name),
                    selectedColor: MoreUi.blue,
                    backgroundColor: MoreUi.card,
                    labelStyle: TextStyle(
                      color: _filter == name ? MoreUi.text : MoreUi.muted,
                      fontSize: 13,
                    ),
                    side: BorderSide(
                      color: _filter == name ? MoreUi.cyan : MoreUi.border,
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: lines.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _paused
                            ? 'Paused. New lines are kept and show when you resume.'
                            : 'ENROLL: phone/controller Tailscale keys and TsnetUp. '
                                  'PATH: Wi-Fi and cook link route. '
                                  'CLOUD: VPS reader, portal sign-in, controller cloud enable. '
                                  'MQTT/BLE/VPN: events.',
                        style: MoreUi.captionStyle,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                    itemCount: lines.length,
                    itemBuilder: (context, i) {
                      final line = lines[i];
                      final color = switch (line.source) {
                        'CMD' => const Color(0xFFEAB308),
                        'ENROLL' => const Color(0xFFF472B6),
                        'PATH' => const Color(0xFF38BDF8),
                        'MQTT' => MoreUi.cyan,
                        'CLOUD' => const Color(0xFFFB923C),
                        'BLE' => MoreUi.blue,
                        'VPN' => const Color(0xFFA78BFA),
                        _ => MoreUi.text,
                      };
                      final text = _lineText(line);
                      // Long-press copies this line.
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onLongPress: () => _copy(text, 'line'),
                        child: Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          text,
                          style: TextStyle(
                            color: color,
                            fontSize: 12,
                            height: 1.3,
                            fontFamily: 'Menlo',
                          ),
                        ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
