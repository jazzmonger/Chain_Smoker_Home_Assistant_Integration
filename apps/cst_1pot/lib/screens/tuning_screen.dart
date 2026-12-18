import 'dart:convert';

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../esphome_link.dart';
import '../pending_hold.dart';
import '../tuning_catalog.dart';
import '../widgets/cst_settings_list.dart';
import '../pellet_level_hw.dart';

/// PID / tuning view for Home Assistant (shell tab 5).
class TuningScreen extends StatefulWidget {
  const TuningScreen({
    super.key,
    required this.link,
    this.embeddedInShell = false,
  });

  final EsphomeLink link;
  final bool embeddedInShell;

  @override
  State<TuningScreen> createState() => _TuningScreenState();
}

class _TuningScreenState extends State<TuningScreen> {
  Iterable<HaTuningSection> get _visibleSections {
    final showPellet = pelletLevelHardwareAvailableFor(widget.link.state.value);
    return TuningCatalog.sections.where(
      (section) => showPellet || !section.requiresPelletHardware,
    );
  }

  final _draft = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};

  /// Live state lands about once a second. A field the user is typing in, has
  /// typed in, or just applied is not rewritten from it until the controller
  /// echoes the applied value (or the hold times out).
  final _guard = FieldSyncGuard();

  @override
  void dispose() {
    for (final c in _draft.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _focusFor(String id) => _focus.putIfAbsent(id, () {
        final node = FocusNode();
        node.addListener(() => _guard.focus(id, node.hasFocus));
        return node;
      });

  Map<String, dynamic> get _live => widget.link.latestLive ?? const {};

  TextEditingController _ctrl(String id) =>
      _draft.putIfAbsent(id, TextEditingController.new);

  Object? _liveForField(TuningField f) {
    final key = f.liveKey;
    if (key == null) return null;
    if (f.kind == TuningFieldKind.pOff && f.pOffIndex != null) {
      final raw = _live[key];
      if (raw is List && f.pOffIndex! < raw.length) {
        return raw[f.pOffIndex!];
      }
      if (raw is String) {
        try {
          final list = jsonDecode(raw);
          if (list is List && f.pOffIndex! < list.length) {
            return list[f.pOffIndex!];
          }
        } catch (_) {}
      }
      return null;
    }
    if (f.meatProbe != null) {
      if (f.meatCal) {
        final raw = _live['meat_probe_cal_f'];
        final ix = f.meatProbe! - 1;
        if (raw is List && ix < raw.length) return raw[ix];
        if (raw is String) {
          try {
            final list = jsonDecode(raw);
            if (list is List && ix < list.length) return list[ix];
          } catch (_) {}
        }
      } else {
        final raw = _live['meat_probe_en'];
        final ix = f.meatProbe! - 1;
        if (raw is List && ix < raw.length) return raw[ix];
        if (raw is String) {
          try {
            final list = jsonDecode(raw);
            if (list is List && ix < list.length) return list[ix];
          } catch (_) {}
        }
      }
    }
    return _live[key];
  }

  String _fmtLive(TuningField f) {
    final v = _liveForField(f);
    if (v == null) {
      return f.liveKey == null ? 'no echo' : '--';
    }
    if (v is bool) return v ? 'ON' : 'OFF';
    if (v is num) return v == v.roundToDouble() ? '${v.round()}' : '$v';
    return v.toString();
  }

  void _syncDraftFromLive() {
    for (final section in _visibleSections) {
      for (final f in section.fields) {
        if (f.kind == TuningFieldKind.action) continue;
        final v = _liveForField(f);
        if (v is num && _guard.shouldSync(f.id, v)) {
          final text = v == v.roundToDouble() ? '${v.round()}' : '$v';
          final c = _ctrl(f.id);
          if (c.text != text) c.text = text;
        }
      }
    }
  }

  Future<void> _applyField(TuningField field, {bool? boolVal}) async {
    Map<String, dynamic>? payload;
    if (field.kind == TuningFieldKind.bool ||
        field.kind == TuningFieldKind.action) {
      payload = field.buildPayload('', boolVal: boolVal ?? true);
    } else {
      payload = field.buildPayload(_ctrl(field.id).text);
    }
    if (payload == null) return;
    if (field.min != null &&
        field.max != null &&
        field.kind != TuningFieldKind.text &&
        field.kind != TuningFieldKind.action) {
      final n = double.tryParse(_ctrl(field.id).text.trim());
      if (n != null && (n < field.min! || n > field.max!)) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${field.label} must be ${field.min} to ${field.max}${field.unit != null ? ' ${field.unit}' : ''}',
            ),
          ),
        );
        return;
      }
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apply change?'),
        content: Text(
          'Send to controller:\n${const JsonEncoder.withIndent('  ').convert(payload)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.link.haPublishCmd(payload);
      _guard.applied(
        field.id,
        field.kind == TuningFieldKind.bool
            ? (boolVal ?? true)
            : double.tryParse(_ctrl(field.id).text.trim()),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Command sent')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
    }
  }

  String _fmt(Object? v) {
    if (v == null) return '--';
    if (v is bool) return v ? 'ON' : 'OFF';
    if (v is num) return v == v.roundToDouble() ? '${v.round()}' : '$v';
    return v.toString();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.link.state,
        widget.link.mqttStatsTick,
      ]),
      builder: (context, _) {
        _syncDraftFromLive();
        final live = _live;
        final s = widget.link.state.value;
        final body = DecoratedBox(
          decoration: BoxDecoration(gradient: CookTheme.pageGradient),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 720;
              final config = _configColumn();
              final telemetry = _telemetryColumn(live, s);
              if (wide) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: config),
                      const SizedBox(width: 16),
                      Expanded(child: telemetry),
                    ],
                  ),
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  config,
                  const SizedBox(height: 16),
                  telemetry,
                ],
              );
            },
          ),
        );
        if (widget.embeddedInShell) {
          return Scaffold(
            backgroundColor: CookTheme.bgTop,
            body: body,
          );
        }
        return Scaffold(
          backgroundColor: CookTheme.bgTop,
          appBar: AppBar(
            title: const Text('Chain Smoker Tuning'),
            backgroundColor: CookTheme.card,
          ),
          body: body,
        );
      },
    );
  }

  Widget _configColumn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tuning',
          style: TextStyle(
            color: CookTheme.fg,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Apply sends one cst/cmd key (or grouped keys). Live column shows cst/live echo.',
          style: TextStyle(color: CookTheme.muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        for (final section in _visibleSections) ...[
          Text(
            section.title,
            style: TextStyle(
              color: CookTheme.fg,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            section.source,
            style: TextStyle(color: CookTheme.muted, fontSize: 10),
          ),
          const SizedBox(height: 6),
          for (final f in section.fields) _fieldRow(f),
          const SizedBox(height: 14),
        ],
      ],
    );
  }

  Widget _fieldRow(TuningField field) {
    final liveHint = _fmtLive(field);
  final range = field.min != null && field.max != null
      ? ' ${field.min}-${field.max}${field.unit != null ? ' ${field.unit}' : ''}'
      : '';
    final subtitle = 'live: $liveHint$range';

    if (field.kind == TuningFieldKind.action) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(field.label, style: TextStyle(color: CookTheme.fg)),
                  Text(subtitle, style: TextStyle(color: CookTheme.muted, fontSize: 11)),
                ],
              ),
            ),
            FilledButton(
              onPressed: () => _applyField(field, boolVal: true),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
    }

    if (field.kind == TuningFieldKind.bool) {
      final shownVal = _guard.shown(field.id, _liveForField(field));
      final on = shownVal is bool ? shownVal : (shownVal is num ? shownVal != 0 : false);
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(field.label, style: TextStyle(color: CookTheme.fg)),
                  Text(subtitle, style: TextStyle(color: CookTheme.muted, fontSize: 11)),
                ],
              ),
            ),
            Switch(
              value: on,
              onChanged: (v) => _applyField(field, boolVal: v),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(field.label, style: TextStyle(color: CookTheme.fg, fontSize: 13)),
                Text(subtitle, style: TextStyle(color: CookTheme.muted, fontSize: 10)),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: TextField(
              controller: _ctrl(field.id),
              focusNode: _focusFor(field.id),
              onChanged: (_) => _guard.edited(field.id),
              keyboardType: field.kind == TuningFieldKind.text
                  ? TextInputType.text
                  : const TextInputType.numberWithOptions(decimal: true, signed: true),
              style: TextStyle(color: CookTheme.fg, fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: liveHint == 'no echo' ? null : liveHint,
                hintStyle: TextStyle(color: CookTheme.muted),
              ),
            ),
          ),
          const SizedBox(width: 6),
          FilledButton(
            onPressed: () => _applyField(field),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  Widget _telemetryColumn(Map<String, dynamic> live, dynamic s) {
    final rows = <_Kv>[
      _Kv('Go / mode', 'go=${s.go} ${s.cookMode}'),
      _Kv('Phase', _fmt(live['phase'] ?? live['pid_control_phase'])),
      _Kv('Setpoint F', _fmt(live['setpoint_f'] ?? s.setpointF)),
      _Kv('Chamber F', _fmt(live['chamber_f'] ?? s.chamberF)),
      _Kv('Firepot F', _fmt(live['firepot_f'] ?? s.firepotF)),
      _Kv('P-level', _fmt(live['p_level'] ?? s.pLevel)),
      _Kv('Auger', _fmt(live['auger_on'] ?? s.augerOn)),
      _Kv('Auger ON/OFF s', '${_fmt(live['auger_on_s'])}/${_fmt(live['auger_off_s'])}'),
      _Kv('Heat auger ON/OFF s',
          '${_fmt(live['heat_auger_on_s'])}/${_fmt(live['heat_auger_off_s'])}'),
      _Kv('PID auger ON/OFF s',
          '${_fmt(live['pid_auger_on_s'])}/${_fmt(live['pid_auger_off_s'])}'),
      _Kv('Fan / hotrod', '${_fmt(live['fan_on'])}/${_fmt(live['hotrod_on'])}'),
      _Kv('Lighting', _fmt(live['lighting'])),
      _Kv('Relighting', _fmt(live['relighting'])),
      _Kv('Prime', _fmt(live['prime_active'])),
      _Kv('Manual auger/hotrod/fan',
          '${_fmt(live['manual_auger'])}/${_fmt(live['manual_hotrod'])}/${_fmt(live['manual_fan'])}'),
      _Kv('Pellet % / mm',
          '${_fmt(live['pellet_pct'] ?? s.pelletPct)}/${_fmt(live['pellet_distance_mm'] ?? s.pelletDistanceMm)}'),
      _Kv('Wi-Fi', '${live['wifi_ssid'] ?? s.wifiSsid} @ ${live['wifi_ip'] ?? s.wifiIp}'),
      _Kv('RSSI', _fmt(live['wifi_rssi'] ?? live['rssi'])),
      _Kv('Core / comms FW', '${s.firmwareVersion} / ${s.commsFw}'),
      _Kv('Status', _fmt(live['status'] ?? live['status_msg'] ?? s.statusMsg)),
      _Kv('Testing mode', _fmt(live['pid_testing_mode'] ?? live['testing_mode'])),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Live telemetry',
          style: TextStyle(
            color: CookTheme.fg,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        CstSettingsSection(
          children: [
            for (var i = 0; i < rows.length; i++)
              CstSettingsRow(
                title: rows[i].k,
                value: rows[i].v,
                showTopDivider: i > 0,
              ),
          ],
        ),
        const SizedBox(height: 12),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(
            'Raw cst/live JSON',
            style: TextStyle(color: CookTheme.fg, fontSize: 14),
          ),
          children: [
            SelectableText(
              const JsonEncoder.withIndent('  ').convert(live),
              style: TextStyle(
                color: CookTheme.muted,
                fontSize: 10,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Kv {
  const _Kv(this.k, this.v);
  final String k;
  final String v;
}