import 'dart:async';

import 'package:flutter/material.dart';

import '../../esphome_link.dart';
import '../../ha/ha_alerts_settings_api.dart';
import '../../notification_choices.dart';
import '../../pellet_level_hw.dart';
import '../../phone_alerts.dart';
import '../../widgets/cst_settings_list.dart';

/// Settings > Notifications. Phone uses local notifications; HA embed uses notify entities.
class SettingsNotificationsScreen extends StatelessWidget {
  const SettingsNotificationsScreen({super.key, this.link});

  static const route = '/settings/notifications';

  final EsphomeLink? link;

  @override
  Widget build(BuildContext context) {
    if (link != null && link!.capabilities.embedded) {
      return _HaNotificationsPage(link: link!);
    }
    return _PhoneNotificationsPage(link: link);
  }
}

/// Hide Fire went out when the controller reports the firepot sensor off.
bool fireOutNotifyAvailable(EsphomeLink? link) {
  if (link == null) return true;
  return link.state.value.firepotTc;
}

/// Hide Low pellet when the controller reports the hopper sensor missing.
bool pelletNotifyAvailable(EsphomeLink? link) {
  if (link == null) return true;
  return pelletLevelHardwareAvailableFor(link.state.value);
}

class _PhoneNotificationsPage extends StatelessWidget {
  const _PhoneNotificationsPage({this.link});

  final EsphomeLink? link;

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      NotificationChoices.instance,
      if (link != null) link!.state,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final choices = NotificationChoices.instance;
        final showFireOut = fireOutNotifyAvailable(link);
        final showPellet = pelletNotifyAvailable(link);
        return GxSettingsScaffold(
          path: const ['Settings', 'Notifications'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
              footer:
                  'A recipe step still runs when its alert is off. '
                  'The controller name is the notification title.',
              children: [
                CstSettingsRow(
                                    title: 'Allow notifications',
                  subtitle: 'Cook alerts on this phone.',
                  switchValue: choices.allowed,
                  onSwitchChanged: (on) => unawaited(_setAllowed(on)),
                ),
                CstSettingsRow(
                                    showTopDivider: true,
                  title: 'Recipe messages',
                  subtitle: 'Notify steps in a running recipe.',
                  switchValue: choices.recipe,
                  enabled: choices.allowed,
                  onSwitchChanged: (on) => unawaited(_setRecipe(on)),
                ),
                if (showFireOut)
                  CstSettingsRow(
                                    showTopDivider: true,
                    title: 'Fire went out',
                    subtitle: 'Relight started, and relight failed.',
                    switchValue: choices.fireOut,
                    enabled: choices.allowed,
                    onSwitchChanged: (on) => unawaited(choices.setFireOut(on)),
                  ),
                CstSettingsRow(
                                    showTopDivider: true,
                  title: 'Temperature alerts',
                  subtitle: 'When a Temps reading reaches the temperature you set.',
                  switchValue: choices.temperature,
                  enabled: choices.allowed,
                  onSwitchChanged: (on) => unawaited(choices.setTemperature(on)),
                ),
                if (showPellet)
                  CstSettingsRow(
                                    showTopDivider: true,
                    title: 'Low pellet',
                    subtitle: 'When the hopper drops below Warn below.',
                    switchValue: choices.pellet,
                    enabled: choices.allowed,
                    onSwitchChanged: (on) => unawaited(choices.setPellet(on)),
                  ),
              ],
            ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _setAllowed(bool on) async {
    await NotificationChoices.instance.setAllowed(on);
    if (!on) await PhoneAlerts.instance.cancelScheduled();
  }

  Future<void> _setRecipe(bool on) async {
    await NotificationChoices.instance.setRecipe(on);
    if (!on) await PhoneAlerts.instance.cancelScheduled();
  }
}

class _HaNotificationsPage extends StatefulWidget {
  const _HaNotificationsPage({required this.link});

  final EsphomeLink link;

  @override
  State<_HaNotificationsPage> createState() => _HaNotificationsPageState();
}

class _HaNotificationsPageState extends State<_HaNotificationsPage> {
  HaAlertsSettingsApi get _api => widget.link.alertsSettings! as HaAlertsSettingsApi;
  String get _entryId => widget.link.haEntryId ?? '';

  var _loading = true;
  var _saving = false;
  String? _error;
  HaNotifySettings _settings = HaNotifySettings.empty;
  List<HaNotifyTarget> _targets = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    if (_entryId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'No controller selected';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final targets = await _api.listNotifyTargets();
      final settings = await _api.loadSettings(_entryId);
      if (!mounted) return;
      setState(() {
        _targets = targets;
        _settings = _mapFromHaStorage(settings);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  HaNotifySettings _mapFromHaStorage(HaNotifySettings raw) {
    return HaNotifySettings(
      enabled: raw.enabled,
      recipe: raw.recipe,
      fireOut: raw.fireOut,
      temperature: raw.temperature,
      pellet: raw.pellet,
      notifyTarget: raw.notifyTarget,
    );
  }

  Future<void> _save(HaNotifySettings next) async {
    if (_entryId.isEmpty) return;
    setState(() {
      _saving = true;
      _settings = next;
    });
    try {
      await _api.saveSettings(_entryId, next);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _patch({
    bool? enabled,
    bool? recipe,
    bool? fireOut,
    bool? temperature,
    bool? pellet,
    String? notifyTarget,
  }) async {
    final next = HaNotifySettings(
      enabled: enabled ?? _settings.enabled,
      recipe: recipe ?? _settings.recipe,
      fireOut: fireOut ?? _settings.fireOut,
      temperature: temperature ?? _settings.temperature,
      pellet: pellet ?? _settings.pellet,
      notifyTarget: notifyTarget ?? _settings.notifyTarget,
    );
    await _save(next);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.link.state,
      builder: (context, _) {
        final showFireOut = fireOutNotifyAvailable(widget.link);
        final showPellet = pelletNotifyAvailable(widget.link);
        return GxSettingsScaffold(
          path: const ['Settings', 'Notifications'],
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      children: [
                        CstSettingsSection(
                        footer:
                            'Home Assistant delivers alerts to the notify target below. '
                            'Recipe steps still run when a category is off.',
                        children: [
                          CstSettingsRow(
                                                    title: 'Allow notifications',
                            subtitle: 'Cook alerts through Home Assistant.',
                            switchValue: _settings.enabled,
                            enabled: !_saving,
                            onSwitchChanged: (on) => unawaited(_patch(enabled: on)),
                          ),
                          CstSettingsRow(
                                                    showTopDivider: true,
                            title: 'Notify target',
                            subtitle: _settings.notifyTarget.isEmpty
                                ? 'Pick a notify entity'
                                : _settings.notifyTarget,
                            enabled: _settings.enabled && !_saving,
                            onTap: _settings.enabled && !_saving
                                ? () => unawaited(_pickTarget())
                                : null,
                          ),
                          CstSettingsRow(
                                                    showTopDivider: true,
                            title: 'Recipe messages',
                            subtitle: 'Notify steps in a running recipe.',
                            switchValue: _settings.recipe,
                            enabled: _settings.enabled && !_saving,
                            onSwitchChanged: (on) => unawaited(_patch(recipe: on)),
                          ),
                          if (showFireOut)
                            CstSettingsRow(
                                                    showTopDivider: true,
                              title: 'Fire went out',
                              subtitle: 'Relight started, and relight failed.',
                              switchValue: _settings.fireOut,
                              enabled: _settings.enabled && !_saving,
                              onSwitchChanged: (on) => unawaited(_patch(fireOut: on)),
                            ),
                          CstSettingsRow(
                                                    showTopDivider: true,
                            title: 'Temperature alerts',
                            subtitle: 'When a Temps reading reaches the limit you set.',
                            switchValue: _settings.temperature,
                            enabled: _settings.enabled && !_saving,
                            onSwitchChanged: (on) => unawaited(_patch(temperature: on)),
                          ),
                          if (showPellet)
                            CstSettingsRow(
                                                    showTopDivider: true,
                              title: 'Low pellet',
                              subtitle: 'When the hopper drops below Warn below.',
                              switchValue: _settings.pellet,
                              enabled: _settings.enabled && !_saving,
                              onSwitchChanged: (on) => unawaited(_patch(pellet: on)),
                            ),
                        ],
                      ),
                      ],
                    ),
        );
      },
    );
  }

  Future<void> _pickTarget() async {
    if (_targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No notify entities in Home Assistant')),
      );
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return ListView(
          children: [
            ListTile(
              title: const Text('None'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
            for (final t in _targets)
              ListTile(
                title: Text(t.name),
                subtitle: Text(t.entityId),
                onTap: () => Navigator.pop(ctx, t.entityId),
              ),
          ],
        );
      },
    );
    if (picked == null) return;
    await _patch(notifyTarget: picked);
  }
}