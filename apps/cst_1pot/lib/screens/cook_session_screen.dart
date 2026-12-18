import 'dart:async';

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../portal_api.dart';
import '../temp_history.dart';
import '../widgets/cook_chamber_graph.dart';
import '../widgets/cst_settings_list.dart';

String cookSessionStatusLabel(String status) {
  switch (status) {
    case 'open':
      return 'Open';
    case 'cooling':
      return 'Cooling';
    case 'completed':
      return 'Completed';
    case 'abandoned':
      return 'Abandoned';
    default:
      if (status.isEmpty) return '';
      return status[0].toUpperCase() + status.substring(1);
  }
}

String cookSessionModeLabel(String? mode) {
  switch (mode) {
    case 'hold':
      return 'Heat';
    case 'smoke_all':
    case 'smoke_heat':
    case 'smoke_only':
      return 'Smoke';
    default:
      return '';
  }
}

String cookSessionWhen(DateTime? at) {
  if (at == null) return '';
  final local = at.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final h = local.hour;
  final hr = h % 12 == 0 ? 12 : h % 12;
  final min = local.minute.toString().padLeft(2, '0');
  final ap = h >= 12 ? 'PM' : 'AM';
  return '${months[local.month - 1]} ${local.day}, $hr:$min $ap';
}

String cookSessionDuration(PortalCookSession session) {
  var seconds = session.durationS;
  if (seconds == null &&
      session.startedAt != null &&
      (session.status == 'open' || session.status == 'cooling')) {
    seconds = DateTime.now().toUtc().difference(session.startedAt!.toUtc()).inSeconds;
  }
  if (seconds == null || seconds < 0) return '--';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  return '$h:${m.toString().padLeft(2, '0')}';
}

/// One cook from the portal: chamber in yellow, setpoint in the graph set color.
class CookSessionScreen extends StatefulWidget {
  const CookSessionScreen({
    super.key,
    required this.session,
    required this.unitsFahrenheit,
  });

  final PortalCookSession session;
  final bool unitsFahrenheit;

  @override
  State<CookSessionScreen> createState() => _CookSessionScreenState();
}

class _CookSessionScreenState extends State<CookSessionScreen> {
  final _api = PortalApi();
  TempHistory? _chamber;
  TempHistory? _setpoint;
  var _loading = true;
  String? _error;
  Timer? _live;

  bool get _liveSession =>
      widget.session.status == 'open' || widget.session.status == 'cooling';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (_liveSession) {
      _live = Timer.periodic(const Duration(seconds: 15), (_) {
        unawaited(_load(quiet: true));
      });
    }
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet && mounted) {
      setState(() {
        _loading = _chamber == null;
        _error = null;
      });
    }
    try {
      final body = await _api.fetchCookSessionGraph(widget.session.id);
      if (!mounted) return;
      if (body == null) {
        setState(() {
          _loading = false;
          _error = 'Could not load this cook.';
        });
        return;
      }
      final built = _histories(body);
      setState(() {
        _chamber = built.$1;
        _setpoint = built.$2;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load this cook.';
      });
    }
  }

  (TempHistory, TempHistory) _histories(Map<String, dynamic> body) {
    final chamber = TempHistory(maxSamples: 20000);
    final setpoint = TempHistory(maxSamples: 20000);
    final samples = body['samples'];
    if (samples is List) {
      for (final raw in samples) {
        final map = raw is Map<String, dynamic>
            ? raw
            : raw is Map
                ? Map<String, dynamic>.from(raw)
                : null;
        if (map == null) continue;
        final t = map['t'];
        if (t is! num) continue;
        final at = DateTime.fromMillisecondsSinceEpoch(t.toInt(), isUtc: true);
        final pit = map['pit_f'];
        if (pit is num && pit.toDouble() >= 0) {
          chamber.push(pit.toDouble(), force: true, at: at);
        }
        final sp = map['setpoint_f'];
        if (sp is num && sp.toDouble() >= 0) {
          setpoint.push(sp.toDouble(), force: true, at: at);
        }
      }
    }
    final last = chamber.samples.isNotEmpty
        ? chamber.samples.last.at
        : setpoint.samples.isNotEmpty
            ? setpoint.samples.last.at
            : null;
    if (last != null) {
      final shift = DateTime.now().difference(last);
      chamber.shift(shift);
      setpoint.shift(shift);
    }
    return (chamber, setpoint);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final mode = cookSessionModeLabel(session.startMode);
    final when = cookSessionWhen(session.startedAt);
    final bits = <String>[
      if (mode.isNotEmpty) mode,
      if (when.isNotEmpty) when,
      cookSessionDuration(session),
      if (cookSessionStatusLabel(session.status).isNotEmpty)
        cookSessionStatusLabel(session.status),
    ];
    final chamber = _chamber;
    final span = _span(chamber);
    final title = session.title.trim().isEmpty ? 'Cook' : session.title.trim();
    return GxSettingsScaffold(
      path: ['Recipes', title],
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: CookTheme.pageGradient),
        child: RefreshIndicator(
          color: CookTheme.tint,
          onRefresh: () => _load(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Text(
                bits.join('  '),
                style: TextStyle(color: CookTheme.muted, fontSize: 14, height: 1.35),
              ),
              const SizedBox(height: 16),
              if (_loading && chamber == null)
                const Padding(
                  padding: EdgeInsets.only(top: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null && (chamber == null || chamber.samples.isEmpty))
                Padding(
                  padding: const EdgeInsets.only(top: 48),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: CookTheme.muted, fontSize: 15, height: 1.35),
                  ),
                )
              else if (chamber == null || chamber.samples.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 48),
                  child: Text(
                    'No temperature samples for this cook.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: CookTheme.muted, fontSize: 15, height: 1.35),
                  ),
                )
              else
                SizedBox(
                  height: 320,
                  child: CookChamberGraph(
                    history: chamber,
                    window: span,
                    windowLimit: span,
                    elapsedOrigin: chamber.firstAt,
                    unitsFahrenheit: widget.unitsFahrenheit,
                    extraSeries: _setpoint != null && _setpoint!.samples.isNotEmpty
                        ? [
                            (
                              history: _setpoint!,
                              color: CookTheme.graphSetLine,
                              label: 'Set',
                            ),
                          ]
                        : const [],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Duration _span(TempHistory? chamber) {
    const minSpan = Duration(minutes: 5);
    final first = chamber?.firstAt;
    if (first == null) return minSpan;
    final d = DateTime.now().difference(first);
    if (d < minSpan) return minSpan;
    return d;
  }
}
