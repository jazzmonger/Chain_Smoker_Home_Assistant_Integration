import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_setup_store.dart';
import '../../about_diagnostics.dart';
import '../../app_version.dart';
import '../../portal_api.dart';
import '../../controller_identity.dart';
import '../../controller_registry.dart';
import '../../esphome_link.dart';
import '../../firmware_catalog.dart';
import '../../app_color_theme.dart';
import '../../phone_app_theme.dart';
import '../../phone_text_scale.dart';
import '../../home_assistant_link.dart';
import '../../cook_theme.dart';
import '../../more_ui.dart';
import '../../widgets/childproof_pin_pad.dart';
import '../../ha/ha_integration_about.dart';
import '../../widgets/cook_chamber_graph.dart';
import '../../widgets/cst_settings_list.dart';
import '../../widgets/ha_about_integration_section.dart';
import '../../widgets/settings_numeric_stepper.dart';
import '../../chamber_rtd_cal.dart';
import '../../temp_units.dart';
import '../../models/device_state.dart';
import '../../widgets/onboarding/chain_smoker_logo.dart';
import 'settings_nav.dart';
import 'settings_wifi_reconfigure_screen.dart';

abstract final class _Routes {
  static const wifi = '/settings/wifi';
  static const units = '/settings/units';
  static const theme = '/settings/theme';
  static const fontSize = '/settings/font-size';
  static const brightness = '/settings/brightness';
  static const backlightSleep = '/settings/backlight-sleep';
  static const timeZone = '/settings/time-zone';
  static const childproof = '/settings/childproof';
  static const relight = '/settings/relight';
  static const chamberCal = '/settings/chamber-cal';
  static const pelletCal = '/settings/pellet-cal';
  static const factoryReset = '/settings/factory-reset';
  static const firmware = '/settings/firmware';
  static const about = '/settings/about';
  static const homeAssistant = '/settings/home-assistant';
  static const controllerIdentity = '/settings/controller-identity';
}

class SettingsWifiScreen extends StatelessWidget {
  const SettingsWifiScreen({
    super.key,
    required this.link,
    required this.onOpenConnect,
    this.demoRunning = false,
  });

  static const route = _Routes.wifi;

  final EsphomeLink link;
  final VoidCallback onOpenConnect;
  final bool demoRunning;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        link.state,
        link.mqttStatsTick,
        ControllerRegistry.instance,
      ]),
      builder: (context, _) {
        final s = link.state.value;
        final profile = ControllerRegistry.instance.activeProfile;
        final activeId = ControllerRegistry.instance.activeDeviceId ?? '';
        final host = ControllerIdentity.fullC5LanHostname(
          deviceId: activeId,
          profileLanHost: profile?.lanHost,
          liveLanHostname: s.lanHostname,
        );
        final smokerIp =
            s.wifiIp.trim().isNotEmpty ? s.wifiIp.trim() : link.connectedIpv4;
        final ssidLabel = s.wifiSsid.isNotEmpty ? s.wifiSsid : '--';
        return GxSettingsScaffold(
          path: const ['Settings', 'Connection', 'Wi-Fi'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                header: 'Network',
                footer: 'Cook control uses your home Wi-Fi.',
                children: [
                  CstSettingsRow(
                    title: 'Hostname',
                    value: host,
                    valueOnNewLine: true,
                    connected: host != '--',
                  ),
                  CstSettingsRow(
                    title: 'SSID',
                    value: ssidLabel == 'Not linked' ? '--' : ssidLabel,
                    connected: s.grillWifiStaUp == true && s.wifiSsid.isNotEmpty,
                  ),
                  CstSettingsRow(
                    title: 'IP address',
                    value: smokerIp.isEmpty ? '--' : smokerIp,
                    connected: s.grillWifiStaUp == true && smokerIp.isNotEmpty,
                  ),
                ],
              ),
              if (!demoRunning &&
                  link.capabilities.wifiProvision &&
                  link.capabilities.ble)
                CstSettingsSection(
                  header: 'Change network',
                  footer:
                      'Bluetooth turns on first so this phone stays connected while the controller changes networks.',
                  children: [
                    CstSettingsRow(
                      title: 'Change Wi-Fi network',
                      subtitle:
                          'Turns on Bluetooth, then scans from the controller.',
                      showChevron: true,
                      onTap: () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => SettingsWifiReconfigureScreen(
                              link: link,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Full identifiers for the active controller (multi-unit debugging).
class SettingsControllerIdentityScreen extends StatelessWidget {
  const SettingsControllerIdentityScreen({super.key, required this.link});

  static const route = _Routes.controllerIdentity;

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([link.state, ControllerRegistry.instance]),
      builder: (context, _) {
        final s = link.state.value;
        final profile = ControllerRegistry.instance.activeProfile;
        final activeId = ControllerRegistry.instance.activeDeviceId ?? '';
        final friendly = AboutDiagnostics.controllerDisplayName(
          s,
          profileName: profile?.displayName,
        );
        final c5Host = ControllerIdentity.fullC5LanHostname(
          deviceId: activeId,
          profileLanHost: profile?.lanHost,
          liveLanHostname: s.lanHostname,
        );
        final liveReported = s.lanHostname.trim();
        final phoneRegistry = ControllerIdentity.phoneRegistryDeviceId(activeId);
        final liveMqtt = link.liveMqttDeviceId.isNotEmpty
            ? ControllerIdentity.radioDeviceId(
                registryDeviceId: activeId,
                liveMqttDeviceId: link.liveMqttDeviceId,
              )
            : '--';
        final savedBleHost = ControllerIdentity.profileLanHostOrDash(profile);
        final mqttId = profile?.mqttId?.trim() ?? '';
        final mismatch = link.controllerIdentityMismatch;
        final mismatchCaption = mismatch
            ? 'Live MQTT device id does not match the controller selected on this phone. '
                'Cook controls stay off until they match.'
            : null;
        return GxSettingsScaffold(
          path: const [
            'Settings',
            'Beta test',
            'Controller identity',
          ],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              if (mismatchCaption != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    mismatchCaption,
                    style: const TextStyle(
                      color: Color(0xFFF472B6),
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              CstSettingsSection(
                header: 'Active on this phone',
                footer:
                    'Use the C5 LAN hostname and live MQTT device id to tell units apart when friendly names match.',
                children: [
                  CstSettingsRow(
                    title: 'Friendly name',
                    value: friendly,
                    valueOnNewLine: true,
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'C5 LAN hostname',
                    value: c5Host,
                    valueOnNewLine: true,
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Live report (MQTT/HTTP)',
                    value: liveReported.isEmpty ? '--' : liveReported,
                    valueOnNewLine: true,
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Live MQTT device id',
                    value: liveMqtt,
                    valueOnNewLine: true,
                    valueColor: mismatch ? const Color(0xFFF472B6) : null,
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Phone registry id',
                    value: phoneRegistry,
                    valueOnNewLine: true,
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Saved BLE LAN host',
                    value: savedBleHost,
                    valueOnNewLine: true,
                  ),
                  if (mqttId.isNotEmpty)
                    CstSettingsRow(
                      showTopDivider: true,
                      title: 'Cloud MQTT device id',
                      value: mqttId,
                      valueOnNewLine: true,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsHomeAssistantScreen extends StatefulWidget {
  const SettingsHomeAssistantScreen({
    super.key,
    required this.link,
    required this.homeAssistant,
  });

  static const route = _Routes.homeAssistant;

  final EsphomeLink link;
  final HomeAssistantLink homeAssistant;

  @override
  State<SettingsHomeAssistantScreen> createState() =>
      _SettingsHomeAssistantScreenState();
}

class _SettingsHomeAssistantScreenState
    extends State<SettingsHomeAssistantScreen> {
  final _controller = TextEditingController();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = await AppSetupStore.loadHomeAssistantBaseUrl();
    if (saved != null && saved.isNotEmpty) {
      _controller.text = saved;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final raw = _controller.text.trim();
    try {
      await widget.link.applyHomeAssistantBaseUrlToGrill(raw);
      await widget.homeAssistant.refreshFromStore();
      if (!mounted) return;
      final ha = widget.homeAssistant.state.value;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !ha.configured
                ? 'Home Assistant cleared on phone and controller.'
                : 'Sent ${ha.baseUrl} to the controller.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.homeAssistant.state,
        widget.link.state,
      ]),
      builder: (context, _) {
        final ha = widget.homeAssistant.state.value;
        final grillLinked = widget.link.state.value.haApiLinked;
        final statusValue = !ha.configured
            ? 'Off'
            : grillLinked
            ? 'Connected'
            : 'Waiting';
        return GxSettingsScaffold(
          path: const ['Settings', 'Remote Access', 'Home Assistant'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                header: 'Address',
                footer:
                    'Example: homeassistant.local or http://192.168.1.50:8123. '
                    'Leave blank to disable. The phone does not contact Home Assistant; '
                    'the controller expects the HA API after you save.',
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: TextField(
                      controller: _controller,
                      enabled: !_loading,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      style: TextStyle(color: MoreUi.text),
                      decoration: InputDecoration(
                        hintText: 'Not configured',
                        hintStyle: TextStyle(color: MoreUi.muted),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Controller HA API',
                    value: statusValue,
                    valueColor: ha.configured && grillLinked ? MoreUi.cyan : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _loading
                                ? null
                                : () async {
                                    _controller.clear();
                                    try {
                                      await widget.link
                                          .applyHomeAssistantBaseUrlToGrill('');
                                      await widget.homeAssistant.clear();
                                    } catch (e) {
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('$e')),
                                      );
                                    }
                                  },
                            child: const Text('Clear'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            onPressed: _loading ? null : _save,
                            child: const Text('Save and send to controller'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsUnitsScreen extends StatelessWidget {
  const SettingsUnitsScreen({super.key, required this.link});

  static const route = _Routes.units;

  final EsphomeLink link;

  Future<void> _pick(BuildContext context, bool fahrenheit) async {
    try {
      await link.applyUnitsDisplayPreference(fahrenheit);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final f = link.state.value.unitsFahrenheit;
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Units'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                footer:
                    'Default is Fahrenheit on panel and phone. Celsius only after you pick it here or on the panel. '
                    'The app re-applies your choice when the grill reconnects.',
                children: [
                  CstSettingsRow(
                    title: 'Fahrenheit',
                    radio: true,
                    selected: f,
                    onTap: () => _pick(context, true),
                  ),
                  CstSettingsRow(
                    title: 'Celsius',
                    radio: true,
                    selected: !f,
                    showTopDivider: true,
                    onTap: () => _pick(context, false),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsThemeScreen extends StatelessWidget {
  const SettingsThemeScreen({super.key});

  static const route = _Routes.theme;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PhoneAppTheme.instance,
      builder: (context, _) {
        final current = PhoneAppTheme.instance.colors.id;
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Theme'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                footer:
                    'This phone app only. The controller panel is not changed. '
                    'Alarms, the connected mark, and the BLE badge keep their colors.',
                children: [
                  for (var i = 0; i < AppColorTheme.all.length; i++)
                    CstSettingsRow(
                      showTopDivider: i > 0,
                      title: AppColorTheme.all[i].name,
                      subtitle: AppColorTheme.all[i].light
                          ? 'For outdoors in the sun'
                          : null,
                      leadingChild: _ThemeDots(theme: AppColorTheme.all[i]),
                      radio: true,
                      selected: current == AppColorTheme.all[i].id,
                      onTap: () => unawaited(
                        PhoneAppTheme.instance.setTheme(AppColorTheme.all[i].id),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ThemeDots extends StatelessWidget {
  const _ThemeDots({required this.theme});

  final AppColorTheme theme;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final color in [theme.bg, theme.primary, theme.live]) ...[
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF8E8E93), width: 1),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ],
    );
  }
}

class SettingsFontSizeScreen extends StatelessWidget {
  const SettingsFontSizeScreen({super.key});

  static const route = _Routes.fontSize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: PhoneFontSize.instance,
      builder: (context, _) {
        final font = PhoneFontSize.instance;
        final home = PhoneTextScale.homeBase(MediaQuery.sizeOf(context)) * font.step;
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Font size'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(home),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: MoreUi.blue,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      child: Text(
                        'Preview font size',
                        style: TextStyle(
                          color: Color(0xFFFFFFFF),
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Drag the slider to set the font size.',
                style: TextStyle(color: MoreUi.text, fontSize: 17, height: 1.3),
              ),
              const SizedBox(height: 12),
              Text(
                'This changes type in this phone app. The controller panel is not changed.',
                style: TextStyle(color: MoreUi.muted, fontSize: 15, height: 1.35),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Text(
                    'A',
                    style: TextStyle(color: MoreUi.muted, fontSize: 13),
                  ),
                  const Spacer(),
                  Text(
                    font.label,
                    style: TextStyle(
                      color: MoreUi.text,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'A',
                    style: TextStyle(color: MoreUi.text, fontSize: 24, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: MoreUi.cyan,
                  inactiveTrackColor: MoreUi.tertiary,
                  thumbColor: const Color(0xFFFFFFFF),
                  overlayColor: MoreUi.cyan.withValues(alpha: 0.18),
                  activeTickMarkColor: MoreUi.cyan,
                  inactiveTickMarkColor: MoreUi.muted,
                ),
                child: Slider(
                  value: font.index.toDouble(),
                  min: 0,
                  max: (PhoneFontSize.steps.length - 1).toDouble(),
                  divisions: PhoneFontSize.steps.length - 1,
                  label: font.label,
                  onChanged: (v) => unawaited(font.setIndex(v.round())),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsBrightnessScreen extends StatelessWidget {
  const SettingsBrightnessScreen({super.key, required this.link});

  static const route = _Routes.brightness;

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final v = link.state.value.brightnessPct.round();
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Panel backlight'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                children: [
                  CstSettingsRow(
                    title: 'Panel backlight',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        settingsStepperButton(context, '-', () => link.adjustBrightness(-1)),
                        settingsStepperCenter(
                          context,
                          text: '$v%',
                          onTap: () => unawaited(
                            promptSettingsNumber(
                              context,
                              title: 'Panel backlight',
                              initialText: '$v',
                              hint: '10 to 100',
                              onSubmit: (n) => link.setBrightnessPct(n),
                            ),
                          ),
                        ),
                        settingsStepperButton(context, '+', () => link.adjustBrightness(1)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsBacklightSleepScreen extends StatelessWidget {
  const SettingsBacklightSleepScreen({super.key, required this.link});

  static const route = _Routes.backlightSleep;

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final v = link.state.value.backlightSleepMin;
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Backlight sleep'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                footer:
                    'After this long with no touch, the panel dims to 20%. '
                    'One touch wakes it to the saved backlight. 5 minute steps, 5 to 240.',
                children: [
                  CstSettingsRow(
                    title: 'Backlight sleep',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        settingsStepperButton(
                          context,
                          '-',
                          () => unawaited(link.adjustBacklightSleep(-1)),
                        ),
                        settingsStepperCenter(
                          context,
                          text: '$v min',
                          onTap: () => unawaited(
                            promptSettingsNumber(
                              context,
                              title: 'Backlight sleep',
                              initialText: '$v',
                              hint: '5 to 240 min',
                              onSubmit: (n) => link.setBacklightSleepMin(n.round()),
                            ),
                          ),
                        ),
                        settingsStepperButton(
                          context,
                          '+',
                          () => unawaited(link.adjustBacklightSleep(1)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsTimeZoneScreen extends StatelessWidget {
  const SettingsTimeZoneScreen({super.key, required this.link});

  static const route = _Routes.timeZone;
  static const ids = [
    'eastern',
    'central',
    'mountain',
    'pacific',
    'alaska',
    'hawaii',
    'arizona',
    'utc',
  ];
  static const labels = [
    'Eastern',
    'Central',
    'Mountain',
    'Pacific',
    'Alaska',
    'Hawaii',
    'Arizona',
    'UTC',
  ];

  final EsphomeLink link;

  static String labelFor(String id) {
    final i = ids.indexOf(id);
    if (i < 0) return 'Phone';
    return labels[i];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final current = link.state.value.tzId;
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Time zone'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                footer: current.isEmpty
                    ? 'The panel is using the phone clock offset until you pick a zone.'
                    : 'The controller keeps this zone. A later phone offset does not replace it.',
                children: [
                  for (var i = 0; i < ids.length; i++)
                    CstSettingsRow(
                      title: labels[i],
                      radio: true,
                      selected: current == ids[i],
                      showTopDivider: i > 0,
                      onTap: () => unawaited(link.setTimeZone(ids[i])),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsChildproofScreen extends StatelessWidget {
  const SettingsChildproofScreen({super.key, required this.link});

  static const route = _Routes.childproof;

  final EsphomeLink link;

  Future<void> _setLock(BuildContext context, bool on) async {
    if (!on) {
      try {
        await link.setChildproofLock(enabled: false);
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
      return;
    }
    link.stageChildproofLock(true);
    final pin = await showChildproofPinDialog(context);
    if (pin == null || !context.mounted) {
      link.abandonChildproofLockStage();
      return;
    }
    try {
      await link.setChildproofLock(enabled: true, pin: pin);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _bumpTimer(BuildContext context, int direction) async {
    try {
      await link.adjustChildproofIdleMin(direction);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _changePin(BuildContext context, bool enabled) async {
    final pin = await showChildproofPinDialog(
      context,
      title: 'New childproof code',
    );
    if (pin == null || !context.mounted) return;
    try {
      await link.setChildproofLock(enabled: enabled, pin: pin);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final s = link.state.value;
        final on = s.childproofLockEnabled;
        final live = s.connected;
        return GxSettingsScaffold(
          path: const ['Settings', 'Display', 'Childproof lock'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                footer:
                    '4-digit code stored on the controller. After the timer with no panel touch, the controller locks.',
                children: [
                  CstSettingsRow(
                    title: 'Childproof lock',
                    switchValue: on,
                    enabled: live,
                    onSwitchChanged: live ? (v) => unawaited(_setLock(context, v)) : null,
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Lock timer',
                    subtitle: 'No panel touch for this long, then the controller locks.',
                    enabled: live,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        settingsStepperButton(
                          context,
                          '-',
                          live ? () => unawaited(_bumpTimer(context, -1)) : () {},
                        ),
                        settingsStepperCenter(
                          context,
                          text: '${s.childproofIdleMin} min',
                          onTap: () {},
                        ),
                        settingsStepperButton(
                          context,
                          '+',
                          live ? () => unawaited(_bumpTimer(context, 1)) : () {},
                        ),
                      ],
                    ),
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Change code',
                    subtitle: 'Plain 4 digits. Stored on the controller.',
                    showChevron: true,
                    enabled: live,
                    onTap: live ? () => unawaited(_changePin(context, on)) : null,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsRelightScreen extends StatelessWidget {
  const SettingsRelightScreen({super.key, required this.link});

  static const route = _Routes.relight;

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final s = link.state.value;
        final uf = s.unitsFahrenheit;
        final display = TempUnits.displayFromF(s.relightF, uf).round();
        return GxSettingsScaffold(
          path: const ['Settings', 'Cook', 'Firepot relight temperature'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                header: 'Relight threshold',
                footer:
                    '10 ${TempUnits.suffix(uf)} steps on panel. Stored on controller (NVS).',
                children: [
                  CstSettingsRow(
                    title: 'Firepot relight',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        settingsStepperButton(context, '-', () => link.adjustRelightF(-1)),
                        settingsStepperCenter(
                          context,
                          text: TempUnits.format(s.relightF, uf),
                          onTap: () => unawaited(
                            promptSettingsNumber(
                              context,
                              title: 'Firepot relight',
                              initialText: '$display',
                              hint: uf
                                  ? '122 to 750 F'
                                  : '50 to 399 C',
                              onSubmit: (n) async {
                                final f = TempUnits.parseToF('$n', uf);
                                if (f != null) {
                                  await link.setRelightF(f);
                                }
                              },
                            ),
                          ),
                        ),
                        settingsStepperButton(context, '+', () => link.adjustRelightF(1)),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsChamberCalScreen extends StatelessWidget {
  const SettingsChamberCalScreen({super.key, required this.link});

  static const route = _Routes.chamberCal;

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final s = link.state.value;
        final uf = s.unitsFahrenheit;
        final chamber = s.chamberF;
        final chamberLabel = chamber == null
            ? '--'
            : TempUnits.format(chamber, uf, decimals: 1);
        final offsetLabel = ChamberRtdCal.formatUserDelta(
          s.chamberCalOffsetF,
          unitsFahrenheit: uf,
        );
        return GxSettingsScaffold(
          path: const ['Settings', 'Cook', 'Chamber calibration'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                header: 'Live chamber',
                footer:
                    '1 ${TempUnits.suffix(uf)} trim steps on panel. 0 = no offset.',
                children: [
                  CstSettingsRow(
                    title: 'Chamber',
                    trailing: Text(
                      chamberLabel,
                      style: MoreUi.valueStyle.copyWith(
                        color: CookTheme.neon,
                      ),
                    ),
                  ),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Cal trim',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        settingsStepperButton(
                          context,
                          '-',
                          () => link.adjustChamberCalOffsetF(-1),
                        ),
                        settingsStepperCenter(
                          context,
                          text: offsetLabel,
                          onTap: () {
                            final curF = ChamberRtdCal.userDelta(
                              s.chamberCalOffsetF,
                            );
                            final curDisplay = TempUnits.deltaDisplayFromF(
                              curF,
                              uf,
                            ).round();
                            unawaited(
                              promptSettingsNumber(
                                context,
                                title: 'Chamber calibration',
                                initialText: '$curDisplay',
                                hint: '0 = no trim',
                                onSubmit: (n) async {
                                  final deltaF = uf ? n : (n * 9 / 5);
                                  await link.setChamberCalUserDeltaF(deltaF);
                                },
                              ),
                            );
                          },
                        ),
                        settingsStepperButton(
                          context,
                          '+',
                          () => link.adjustChamberCalOffsetF(1),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsPelletCalScreen extends StatefulWidget {
  const SettingsPelletCalScreen({super.key, required this.link});

  static const route = _Routes.pelletCal;

  final EsphomeLink link;

  @override
  State<SettingsPelletCalScreen> createState() => _SettingsPelletCalScreenState();
}

class _SettingsPelletCalScreenState extends State<SettingsPelletCalScreen> {
  Timer? _liveTimer;
  Timer? _eyeTimer;
  double? _seenDist;
  bool _eye = false;

  EsphomeLink get link => widget.link;

  @override
  void initState() {
    super.initState();
    unawaited(link.setPelletCalLive(true));
    link.state.addListener(_onPelletReading);
    _liveTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(link.refreshPelletLiveReadings());
    });
  }

  void _onPelletReading() {
    final dist = link.state.value.pelletDistanceMm;
    if (dist == _seenDist) return;
    _seenDist = dist;
    if (dist == null) return;
    _eyeTimer?.cancel();
    if (mounted) setState(() => _eye = true);
    _eyeTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _eye = false);
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _eyeTimer?.cancel();
    link.state.removeListener(_onPelletReading);
    unawaited(link.setPelletCalLive(false));
    super.dispose();
  }

  Future<void> _pickTof(BuildContext context, bool enabled) async {
    if (!link.state.value.connected) return;
    try {
      await link.setPelletTofEnabled(enabled);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link.state,
      builder: (context, _) {
        final empty = link.state.value.pelletCalEmptyMm.round();
        final full = link.state.value.pelletCalFullMm.round();
        final tofOn = link.state.value.pelletTofEnabled;
        final dist = link.state.value.pelletDistanceMm;
        final pct = link.state.value.pelletPct;
        final pctClamped = pct == null ? 0.0 : pct.clamp(0.0, 100.0);
        final warnV = link.state.value.pelletWarnPct.round();
        final present = dist != null && dist >= 0 && dist < 8190;
        return GxSettingsScaffold(
          path: const ['Settings', 'Utilities', 'Pellet level'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              if (!present)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                  child: Text(
                    'Pellet sensor not available.',
                    style: TextStyle(color: MoreUi.text, fontSize: 16),
                  ),
                )
              else ...[
                CstSettingsSection(
                  header: 'Pellet sensor',
                  children: [
                    CstSettingsRow(
                      title: 'Sensor on (home)',
                      radio: true,
                      selected: tofOn,
                      onTap: () => _pickTof(context, true),
                    ),
                    CstSettingsRow(
                      title: 'Sensor off',
                      radio: true,
                      selected: !tofOn,
                      showTopDivider: true,
                      onTap: () => _pickTof(context, false),
                    ),
                  ],
                ),
                CstSettingsSection(
                  header: 'Live reading',
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                      child: Row(
                        children: [
                          Text(
                            'Distance: ${dist.round()} mm',
                            style: MoreUi.valueStyle.copyWith(color: MoreUi.text),
                          ),
                          if (_eye) ...[
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.visibility,
                              size: 18,
                              color: Color(0xFFEAB308),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        pct != null ? 'Level: ${pct.round()}%' : 'Level: --%',
                        style: MoreUi.valueStyle.copyWith(color: MoreUi.text),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: pct != null ? pctClamped / 100.0 : 0,
                          minHeight: 22,
                          backgroundColor: const Color(0xFF18181B),
                          color: const Color(0xFF22D3EE),
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                  child: Column(
                    children: [
                      _PelletMarkPill(
                        label: 'Set low level',
                        mm: empty,
                        fill: const Color(0xFF2563EB),
                        border: const Color(0xFF93C5FD),
                        ink: const Color(0xFFFAFAFA),
                        onTap: () => link.setPelletCalEmptyMm(dist),
                        onMmTap: () => unawaited(
                          _promptPelletMarkMm(context, link: link, high: false),
                        ),
                      ),
                      const SizedBox(height: 8),
                      _PelletMarkPill(
                        label: 'Set high level',
                        mm: full,
                        fill: const Color(0xFF0891B2),
                        border: const Color(0xFF22D3EE),
                        ink: const Color(0xFF000000),
                        onTap: () => link.setPelletCalFullMm(dist),
                        onMmTap: () => unawaited(
                          _promptPelletMarkMm(context, link: link, high: true),
                        ),
                      ),
                    ],
                  ),
                ),
                CstSettingsSection(
                  header: 'Low pellet warning',
                  footer: '5% steps match the controller.',
                  children: [
                    CstSettingsRow(
                      title: 'Warn below',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          settingsStepperButton(
                            context,
                            '-',
                            () => link.adjustPelletWarn(-1),
                          ),
                          settingsStepperCenter(
                            context,
                            text: '$warnV%',
                            onTap: () => unawaited(
                              promptSettingsNumber(
                                context,
                                title: 'Low pellet warning',
                                initialText: '$warnV',
                                hint: '5 to 50',
                                onSubmit: (n) => link.setPelletWarnPct(n),
                              ),
                            ),
                          ),
                          settingsStepperButton(
                            context,
                            '+',
                            () => link.adjustPelletWarn(1),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

Future<void> _promptPelletMarkMm(
  BuildContext context, {
  required EsphomeLink link,
  required bool high,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _PelletMarkDialog(link: link, high: high),
  );
}

class _PelletMarkDialog extends StatefulWidget {
  const _PelletMarkDialog({required this.link, required this.high});

  final EsphomeLink link;
  final bool high;

  @override
  State<_PelletMarkDialog> createState() => _PelletMarkDialogState();
}

class _PelletMarkDialogState extends State<_PelletMarkDialog> {
  late int _mm;
  bool _busy = false;
  int? _queued;

  int get _minMm => 20;
  int get _maxMm => widget.high ? 200 : 400;

  @override
  void initState() {
    super.initState();
    _mm = (widget.high
            ? widget.link.state.value.pelletCalFullMm
            : widget.link.state.value.pelletCalEmptyMm)
        .round();
  }

  int _clamp(int mm) {
    if (mm < _minMm) {
      return _minMm;
    }
    if (mm > _maxMm) {
      return _maxMm;
    }
    return mm;
  }

  Future<void> _send(int value) async {
    if (_busy) {
      _queued = value;
      return;
    }
    _busy = true;
    try {
      if (widget.high) {
        await widget.link.setPelletCalFullMm(value.toDouble());
      } else {
        await widget.link.setPelletCalEmptyMm(value.toDouble());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    }
    _busy = false;
    final queued = _queued;
    _queued = null;
    if (queued != null && queued != value) {
      await _send(queued);
    }
  }

  void _setMm(int next) {
    next = _clamp(next);
    if (next == _mm) {
      return;
    }
    setState(() => _mm = next);
    unawaited(_send(next));
  }

  Future<void> _typeValue() async {
    await promptSettingsNumber(
      context,
      title: widget.high ? 'High level' : 'Low level',
      initialText: '$_mm',
      hint: widget.high ? '20 to 200' : '20 to 400',
      onSubmit: (n) async {
        _setMm(n.round());
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1C1C1E),
      title: Text(
        widget.high ? 'High level' : 'Low level',
        style: TextStyle(color: MoreUi.text),
      ),
      content: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _PelletHoldStepButton(
            label: '-',
            onStep: () => _setMm(_mm - 5),
          ),
          settingsStepperCenter(
            context,
            text: '$_mm mm',
            onTap: () => unawaited(_typeValue()),
          ),
          _PelletHoldStepButton(
            label: '+',
            onStep: () => _setMm(_mm + 5),
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _PelletHoldStepButton extends StatefulWidget {
  const _PelletHoldStepButton({required this.label, required this.onStep});

  final String label;
  final VoidCallback onStep;

  @override
  State<_PelletHoldStepButton> createState() => _PelletHoldStepButtonState();
}

class _PelletHoldStepButtonState extends State<_PelletHoldStepButton> {
  Timer? _hold;
  Timer? _repeat;

  void _stop() {
    _hold?.cancel();
    _repeat?.cancel();
    _hold = null;
    _repeat = null;
  }

  void _start() {
    widget.onStep();
    _hold = Timer(const Duration(milliseconds: 350), () {
      _repeat = Timer.periodic(const Duration(milliseconds: 120), (_) {
        widget.onStep();
      });
    });
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _start(),
      onPointerUp: (_) => _stop(),
      onPointerCancel: (_) => _stop(),
      child: settingsStepperButton(context, widget.label, () {}),
    );
  }
}

class _PelletMarkPill extends StatelessWidget {
  const _PelletMarkPill({
    required this.label,
    required this.mm,
    required this.fill,
    required this.border,
    required this.ink,
    required this.onTap,
    required this.onMmTap,
  });

  final String label;
  final int mm;
  final Color fill;
  final Color border;
  final Color ink;
  final VoidCallback onTap;
  final VoidCallback onMmTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Material(
          color: fill,
          shape: StadiumBorder(side: BorderSide(color: border)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Text(
                label,
                style: TextStyle(
                  color: ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
        const Spacer(),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onMmTap,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Text(
                '$mm mm',
                style: MoreUi.valueStyle.copyWith(color: MoreUi.text),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class SettingsFactoryResetScreen extends StatefulWidget {
  const SettingsFactoryResetScreen({
    super.key,
    required this.link,
    required this.onEnterMandatoryBleProvision,
  });

  static const route = _Routes.factoryReset;

  final EsphomeLink link;
  final Future<void> Function() onEnterMandatoryBleProvision;

  @override
  State<SettingsFactoryResetScreen> createState() =>
      _SettingsFactoryResetScreenState();
}

class _SettingsFactoryResetScreenState
    extends State<SettingsFactoryResetScreen> {
  bool _busy = false;

  Future<void> _runReset() async {
    if (widget.link.cookOnForReset) {
      // The controller refuses a reset during a cook. Do not clear this phone
      // either, or it would lose the controller in the middle of the cook.
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: MoreUi.card,
          title: const Text('A cook is on'),
          content: const Text(
            'Factory reset is not available while the controller is cooking. '
            'Turn the cook off, then try again. Nothing was reset.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    setState(() => _busy = true);
    if (!mounted) return;
    final nav = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: MoreUi.card,
          title: const Text('Factory reset'),
          content: const Text(
            'Resetting to factory and rebooting. Please wait.',
          ),
        ),
      ),
    );
    var grillReset = false;
    try {
      grillReset = await widget.link.attemptGrillFactoryReset();
    } on StateError catch (e) {
      if (mounted) {
        nav.pop();
        _snack(e.message);
        setState(() => _busy = false);
      }
      return;
    } catch (_) {
      grillReset = false;
    }
    try {
      await widget.link.clearPhoneSetupForReprovision();
      if (mounted && nav.canPop()) {
        nav.pop();
      }
      await widget.onEnterMandatoryBleProvision();
      if (mounted) {
        _snack(
          grillReset
              ? 'Controller factory reset sent. Set up again with Bluetooth.'
              : 'Could not reach the controller. Phone cleared — set up again when you are near it.',
        );
      }
    } catch (e) {
      if (mounted) {
        _snack('Phone setup could not be cleared ($e).');
      }
    } finally {
      if (mounted && nav.canPop()) {
        nav.pop();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.link.state,
      builder: (context, _) {
        final s = widget.link.state.value;
        return GxSettingsScaffold(
          path: const ['Settings', 'Utilities', 'Factory reset'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                header: 'Controller',
                footer:
                    'Matches factory reset on the panel when '
                    'the app can reach the controller. While a cook is on, nothing is reset. '
                    'With the cook off, the phone forgets pairing so you can re-pair.',
                children: [
                  CstSettingsRow(
                    title: 'Cook',
                    value: s.go ? 'On' : 'Off',
                    valueColor: s.go ? const Color(0xFFFF453A) : null,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FilledButton(
                  onPressed: _busy ? null : _runReset,
                  style: FilledButton.styleFrom(
                    backgroundColor: MoreUi.card,
                    foregroundColor: const Color(0xFFFF453A),
                    minimumSize: const Size.fromHeight(50),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Reset to factory defaults'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class SettingsFirmwareScreen extends StatefulWidget {
  const SettingsFirmwareScreen({super.key, required this.link});

  static const route = _Routes.firmware;

  final EsphomeLink link;

  @override
  State<SettingsFirmwareScreen> createState() => _SettingsFirmwareScreenState();
}

class _FirmwareCardStatus {
  const _FirmwareCardStatus({
    required this.badge,
    required this.badgeColor,
    this.subline,
    this.progressFraction,
    this.progressLabel,
    this.indeterminateBar = false,
    this.warning,
  });

  final String badge;
  final Color badgeColor;
  final String? subline;
  final double? progressFraction;
  final String? progressLabel;
  final bool indeterminateBar;
  final String? warning;
}

class _SettingsFirmwareScreenState extends State<SettingsFirmwareScreen> {
  bool _updateSession = false;
  bool _sawRebootPhase = false;
  bool _sawDownloadProgress = false;
  DateTime? _updateSessionStarted;
  String _targetFirmwareVersion = '';
  String _updateTarget = 'core';
  Timer? _updateWatchdog;
  bool? _updateSucceeded;
  String? _updateFailedMessage;
  final List<String> _activityLog = <String>[];
  bool _loggedInitialPortalCheck = false;
  int _lastLoggedProgress = -2;
  String _lastLoggedFwNote = '';
  bool _queuedCoreAfterComms = false;
  bool _controllerUpdate = false;
  bool _loggedLinkDrop = false;
  String _resultTarget = '';
  bool _checkingUpdates = false;

  static const _updateStartGrace = Duration(seconds: 20);
  static const _updateMaxDuration = Duration(minutes: 20);

  String _timePrefix() {
    final t = DateTime.now();
    final h = t.hour;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  bool _isLinkStatusMessage(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.isEmpty) return false;
    return t.contains('wi-fi connecting') ||
        t.contains('wifi connecting') ||
        t.contains('reconnecting') ||
        t.startsWith('connecting to ') ||
        t == 'connecting...' ||
        t == 'connecting…' ||
        t.contains('controller syncing');
  }

  bool _isCatalogWaitNote(String raw) {
    final t = raw.trim().toLowerCase();
    return t.contains('checking server') || t == 'ready';
  }

  bool _isUpdateFailureNote(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.isEmpty || _isCatalogWaitNote(t)) return false;
    return t.contains('fail') ||
        t.contains('unavailable') ||
        t.contains('could not') ||
        t.contains('try again') ||
        t.contains('missing') ||
        t.contains('rejected') ||
        t.contains('turn the cook');
  }

  /// The line the phone paints when it sends the command ("Updating
  /// Communications first"). The controller has not answered yet, so it is
  /// never a result. Controller notes do not start with "Updating".
  bool _isPhoneStartNote(String raw) {
    return raw.trim().toLowerCase().startsWith('updating ');
  }

  /// Catalog check uses progress 0. That is not a download.
  bool _isTransferProgress(DeviceState s) {
    final note = s.fwUpdateNote.trim().toLowerCase();
    if (_isCatalogWaitNote(note)) return false;
    final p = s.fwProgress;
    if (p > 0 && p < 100) return true;
    return note.contains('download') || note.contains('writing') || note.contains('flashing');
  }

  bool _isSuccessClaim(String raw) {
    final t = raw.trim().toLowerCase();
    return t.contains('successful') || t.contains('update complete');
  }

  /// Step text for the in-progress card. A success sentence stays off until the session ends.
  String? _progressWarning(String note, {required bool indeterminate}) {
    if (note.isEmpty || _isLinkStatusMessage(note) || _isSuccessClaim(note)) {
      return indeterminate ? 'Verifying' : null;
    }
    return note;
  }

  static const _coreBlankPanelLine =
      'The controller screen may stay blank during this step.';

  String? _coreUpdateCardWarning(String note) {
    final progress = _progressWarning(note, indeterminate: false);
    if (progress != null && progress.isNotEmpty) {
      return '$progress\n$_coreBlankPanelLine';
    }
    return _coreBlankPanelLine;
  }

  bool _showCoreBlankBannerHint(DeviceState s) {
    if (!_updateSession || !_barOnCore(s)) return false;
    return s.fwProgress < 100;
  }

  /// Only one image updates at a time (comms first in a both job, then core).
  String? _inferActiveFwImage(DeviceState s) {
    final target = s.fwTarget.trim().toLowerCase();
    final note = s.fwUpdateNote.trim().toLowerCase();

    bool noteNamesCore() {
      if (note.isEmpty) return false;
      if (note.contains('communication')) return false;
      return note.contains('core') ||
          note.contains('flashing core') ||
          note.contains('writing core') ||
          note.contains('downloading core') ||
          note.contains('verifying core');
    }

    bool noteNamesComms() {
      if (note.isEmpty) return false;
      return note.contains('communication') ||
          note.contains('rebooting communication') ||
          note.contains('downloading communication');
    }

    if (noteNamesCore()) return 'core';
    if (noteNamesComms()) return 'comms';
    if (target == 'core' || target == 'comms') return target;
    if (target == 'both') {
      if (_updateSession &&
          _corePhase(s) &&
          firmwareStepActive(
            fwProgress: s.fwProgress,
            fwUpdateNote: s.fwUpdateNote,
          )) {
        return 'core';
      }
      return 'comms';
    }
    if (_updateTarget == 'core') return 'core';
    if (_updateTarget == 'comms') return 'comms';
    return null;
  }

  String get _judgeTarget {
    if (_resultTarget == 'comms' || _resultTarget == 'core' || _resultTarget == 'both') {
      return _resultTarget;
    }
    return _updateTarget;
  }

  String _coreWant() {
    final target = _targetFirmwareVersion.trim();
    if (target.isNotEmpty) return target;
    return widget.link.updateCheck.value.grillVersion.trim();
  }

  bool _imageCaughtUp(String installed, String published, {required bool allowEmptyPublished}) {
    if (installed.trim().isEmpty) return false;
    if (published.trim().isEmpty) return allowEmptyPublished;
    return !grillIsBehind(installed: installed, published: published);
  }

  /// Installed is the new version, or newer than a stale catalog copy.
  bool _versionsCaughtUp(DeviceState s, {required bool allowEmptyPublished}) {
    final check = widget.link.updateCheck.value;
    bool one(String installed, String published) =>
        _imageCaughtUp(installed, published, allowEmptyPublished: allowEmptyPublished);
    switch (_judgeTarget) {
      case 'comms':
        return one(s.commsFw, check.commsVersion);
      case 'both':
        return one(s.commsFw, check.commsVersion) && one(s.firmwareVersion, _coreWant());
      default:
        return one(s.firmwareVersion, _coreWant());
    }
  }

  bool _successConfirmed(DeviceState s, String noteLower) {
    if (!_isSuccessClaim(noteLower)) return false;
    return _versionsCaughtUp(s, allowEmptyPublished: true);
  }

  String? _chosenUpdateTarget(DeviceState s, UpdateCheck check) {
    final commsBehind = grillIsBehind(installed: s.commsFw, published: check.commsVersion);
    final coreBehind = grillIsBehind(installed: s.firmwareVersion, published: check.grillVersion);
    if (commsBehind) return 'both';
    if (coreBehind) return 'core';
    return null;
  }

  bool _barOnComms(DeviceState s) {
    if (!firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote)) {
      return false;
    }
    return _inferActiveFwImage(s) == 'comms';
  }

  bool _barOnCore(DeviceState s) {
    if (!firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote)) {
      return false;
    }
    return _inferActiveFwImage(s) == 'core';
  }

  /// Was / Installing chrome (progress bar only on [_barOnComms]).
  bool _commsInstallUi(DeviceState s) {
    if (_barOnComms(s)) return true;
    if (!_updateSession || _updateFailedMessage != null) return false;
    if (firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote)) {
      return false;
    }
    final img = _inferActiveFwImage(s);
    if (_updateTarget == 'comms') return img != 'core';
    if (_updateTarget == 'both') return img != 'core';
    return false;
  }

  bool _coreInstallUi(DeviceState s) {
    if (_barOnCore(s)) return true;
    if (!_updateSession || _updateFailedMessage != null) return false;
    if (firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote)) {
      return false;
    }
    return _corePhase(s);
  }

  void _logFirmwareCheck(UpdateCheck c, DeviceState s) {
    if (c.commsVersion.isEmpty && c.grillVersion.isEmpty) {
      _appendLogLine('No firmware versions from the server.');
      return;
    }
    if (c.commsVersion.isNotEmpty) {
      final inst = s.commsFw.trim().isEmpty
          ? 'unknown'
          : firmwareVersionLabel(s.commsFw, suffix: commsFwSuffix);
      final latest = firmwareVersionLabel(c.commsVersion, suffix: commsFwSuffix);
      if (grillIsBehind(installed: s.commsFw, published: c.commsVersion)) {
        _appendLogLine('Communications $inst installed. $latest available.');
      } else {
        _appendLogLine('Communications $inst is current.');
      }
    }
    if (c.grillVersion.isNotEmpty) {
      final inst = s.firmwareVersion.trim().isEmpty
          ? 'unknown'
          : firmwareVersionLabel(s.firmwareVersion, suffix: coreFwSuffix);
      final latest = firmwareVersionLabel(c.grillVersion, suffix: coreFwSuffix);
      if (grillIsBehind(installed: s.firmwareVersion, published: c.grillVersion)) {
        _appendLogLine('Core $inst installed. $latest available.');
      } else {
        _appendLogLine('Core $inst is current.');
      }
    }
  }

  void _appendLogLine(String line) {
    if (_isLinkStatusMessage(line)) return;
    _activityLog.insert(0, '${_timePrefix()} $line');
    if (_activityLog.length > 40) {
      _activityLog.removeLast();
    }
  }

  void _appendLog(String line) {
    setState(() => _appendLogLine(line));
  }

  @override
  void initState() {
    super.initState();
    widget.link.firmwareScreenOpen.value = true;
    widget.link.state.addListener(_onLiveState);
    widget.link.firmwareUpdateActive.addListener(_onFirmwareActiveFlag);
    final s = widget.link.state.value;
    final p = s.fwProgress;
    final terminal = firmwareNoteIsTerminal(s.fwUpdateNote);
    final step = firmwareStepActive(fwProgress: p, fwUpdateNote: s.fwUpdateNote);
    final starting = widget.link.firmwareUpdateActive.value && !terminal && p < 0;
    if (step || starting) {
      _updateSession = true;
      widget.link.firmwareUpdateActive.value = true;
      _updateTarget = _liveUpdateTarget(s.fwTarget);
      _controllerUpdate = _updateTarget == 'both';
      _sawDownloadProgress = p >= 0 && p < 100;
      _sawRebootPhase = p >= 100;
      _updateSessionStarted = DateTime.now();
      _armUpdateWatchdog();
    } else if (terminal &&
        s.fwUpdateNote.toLowerCase().contains('fail') &&
        !_versionsCaughtUp(s, allowEmptyPublished: false)) {
      _updateFailedMessage = s.fwUpdateNote.trim();
      _resultTarget = s.fwTarget == 'comms' ? 'comms' : 'core';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_seedActivityLogFromPortal());
    });
  }

  Future<void> _seedActivityLogFromPortal() async {
    await widget.link.checkCloudVersions(refreshPortal: true);
    if (!mounted || _loggedInitialPortalCheck) return;
    final check = widget.link.updateCheck.value;
    final s = widget.link.state.value;
    setState(() {
      _loggedInitialPortalCheck = true;
      _appendLogLine('Checking for updates.');
      _logFirmwareCheck(check, s);
    });
  }

  @override
  void dispose() {
    _updateWatchdog?.cancel();
    widget.link.firmwareScreenOpen.value = false;
    widget.link.firmwareUpdateActive.removeListener(_onFirmwareActiveFlag);
    widget.link.state.removeListener(_onLiveState);
    super.dispose();
  }

  void _armUpdateWatchdog() {
    _updateWatchdog?.cancel();
    _updateWatchdog = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || !_updateSession) return;
      _evaluateUpdateSession(widget.link.state.value);
    });
  }

  void _finishUpdateSession({
    required bool success,
    String? failMessage,
  }) {
    _updateWatchdog?.cancel();
    final sessionKind = _updateTarget;
    final radioLabel = 'Communications';
    final label = sessionKind == 'comms'
        ? radioLabel
        : sessionKind == 'both'
            ? 'Controller'
            : 'Core';
    final fail = failMessage?.trim();
    final detail = (fail != null && fail.isNotEmpty)
        ? fail
        : (success ? '' : 'Unknown error.');
    final uc = widget.link.updateCheck.value;
    final s = widget.link.state.value;
    var queueCore = false;
    if (success &&
        sessionKind == 'comms' &&
        !_controllerUpdate &&
        uc.grillVersion.isNotEmpty &&
        grillIsBehind(installed: s.firmwareVersion, published: uc.grillVersion)) {
      queueCore = true;
    }

    setState(() {
      if (success) {
        final liveNote = s.fwUpdateNote.trim();
        if (liveNote.toLowerCase().contains('current')) {
          _appendLogLine(liveNote);
        } else {
          _appendLogLine('$label update succeeded.');
        }
      } else {
        // The controller's own sentence already names the image and the
        // reason ("Core update failed: no ads touch"). Log it as sent.
        if (detail.toLowerCase().contains('failed')) {
          _appendLogLine(detail);
        } else {
          _appendLogLine('$label update failed: $detail');
        }
      }
      if (queueCore) {
        _appendLogLine('Core queued after $radioLabel.');
      }
      _updateSucceeded = success ? true : null;
      _updateFailedMessage = success ? null : failMessage;
      _updateSession = false;
      _sawRebootPhase = false;
      _sawDownloadProgress = false;
      _updateSessionStarted = null;
      _targetFirmwareVersion = '';
      _resultTarget = sessionKind;
      _updateTarget = 'core';
      _lastLoggedProgress = -2;
      _lastLoggedFwNote = '';
      _loggedLinkDrop = false;
      _queuedCoreAfterComms = queueCore;
    });
    widget.link.firmwareUpdateActive.value = false;
    if (success) {
      unawaited(_refreshPortalAfterUpdate());
    }
  }

  Future<void> _refreshPortalAfterUpdate() async {
    await widget.link.checkCloudVersions(refreshPortal: true);
    if (!mounted) return;
    setState(() {
      _logFirmwareCheck(widget.link.updateCheck.value, widget.link.state.value);
    });
  }

  void _logProgressIfNeeded(DeviceState s) {
    if (!_updateSession) return;
    final p = s.fwProgress;
    final note = s.fwUpdateNote.trim();
    if (note.isNotEmpty &&
        note != _lastLoggedFwNote &&
        !_isLinkStatusMessage(note) &&
        note.toLowerCase() != 'ready' &&
        !_isSuccessClaim(note)) {
      _lastLoggedFwNote = note;
      _appendLog(note);
    }
    if (!_isTransferProgress(s)) return;
    if (p > 0 && p < 100) {
      if (p != _lastLoggedProgress && (p % 10 == 0 || p >= 95)) {
        _lastLoggedProgress = p;
        if (note.isEmpty) {
          _appendLog('Downloading $p%');
        }
      }
      return;
    }
    if (p == 100 && !_sawRebootPhase) {
      final line = note.isNotEmpty &&
              !_isLinkStatusMessage(note) &&
              !_isSuccessClaim(note)
          ? note
          : 'Writing flash';
      if (line != _lastLoggedFwNote) {
        _lastLoggedFwNote = line;
        _appendLog(line);
      }
    }
  }

  void _evaluateUpdateSession(DeviceState s) {
    if (!_updateSession) return;
    _logProgressIfNeeded(s);
    final p = s.fwProgress;
    final note = s.fwUpdateNote.trim();
    final noteLower = note.toLowerCase();
    final started = _updateSessionStarted;
    // Progress 100 is "Verifying …". The new version string can already match
    // while the radio is still checking the image. That is not success.
    final caught = _versionsCaughtUp(s, allowEmptyPublished: _isSuccessClaim(noteLower));
    if (!firmwareProgressIsVerifyHold(p, note) &&
        caught &&
        (_isSuccessClaim(noteLower) || noteLower.contains('fail') || p < 0) &&
        (_sawDownloadProgress || _sawRebootPhase || _isSuccessClaim(noteLower))) {
      _finishUpdateSession(success: true);
      return;
    }

    if (_isTransferProgress(s)) {
      if (!_sawDownloadProgress) {
        setState(() => _sawDownloadProgress = true);
      }
      if (_updateFailedMessage != null || _updateSucceeded != null) {
        setState(() {
          _updateFailedMessage = null;
          _updateSucceeded = null;
        });
      }
      return;
    }

    if (_isUpdateFailureNote(note)) {
      _finishUpdateSession(
        success: false,
        failMessage: note,
      );
      return;
    }

    if (p == 100 && noteLower == 'communications updated') {
      if (!_controllerUpdate || _updateTarget != 'both') {
        setState(() {
          _controllerUpdate = true;
          _updateTarget = 'both';
        });
      }
      if (!_sawRebootPhase) setState(() => _sawRebootPhase = true);
      return;
    }

    if ((p == 100 || p < 0) &&
        _successConfirmed(s, noteLower) &&
        (_sawDownloadProgress || _sawRebootPhase || p == 100)) {
      _finishUpdateSession(success: true);
      return;
    }

    if (p == 100) {
      if (started != null && DateTime.now().difference(started) > _updateMaxDuration) {
        _finishUpdateSession(
          success: false,
          failMessage: 'Update timed out. Check firmware on the controller.',
        );
        return;
      }
      if (!_sawRebootPhase) setState(() => _sawRebootPhase = true);
      return;
    }

    if (p < 0 && noteLower.contains('fail')) {
      _finishUpdateSession(
        success: false,
        failMessage: note.isNotEmpty ? note : 'Update failed.',
      );
      return;
    }

    final target = _targetFirmwareVersion.trim();
    final installed =
        _updateTarget == 'comms' ? s.commsFw.trim() : s.firmwareVersion.trim();
    if (p < 0 && noteLower.contains('complete')) {
      _finishUpdateSession(success: true);
      return;
    }
    // "Core is current" ends the wait. It is a successful flash only when the
    // installed image already matches the version this session started for.
    if (p < 0 && noteLower.contains('current')) {
      final caught = _versionsCaughtUp(s, allowEmptyPublished: false);
      _finishUpdateSession(
        success: caught,
        failMessage: caught ? null : (note.isNotEmpty ? note : 'Core is current.'),
      );
      return;
    }
    if (_controllerUpdate && s.fwTarget != 'core' && !noteLower.contains('core update')) {
      if (p < 0 &&
          note.isNotEmpty &&
          !_isPhoneStartNote(note) &&
          !noteLower.contains('checking server') &&
          !noteLower.contains('current')) {
        _finishUpdateSession(
          success: false,
          failMessage: note,
        );
        return;
      }
      if (started == null) return;
      final elapsed = DateTime.now().difference(started);
      if (elapsed > _updateMaxDuration) {
        _finishUpdateSession(
          success: false,
          failMessage: 'Update timed out. Check firmware on the controller.',
        );
        return;
      }
      if (elapsed > _updateStartGrace &&
          !_sawDownloadProgress &&
          p < 0 &&
          s.connected) {
        _finishUpdateSession(
          success: false,
          failMessage:
              'No download progress from the controller. Stay on home Wi-Fi.',
        );
      }
      return;
    }
    if (p < 0 &&
        (_sawDownloadProgress || _sawRebootPhase) &&
        s.connected &&
        target.isNotEmpty &&
        installed.isNotEmpty) {
      final matched = compareSemver(installed, target) == 0;
      if (matched) {
        _finishUpdateSession(success: true);
        return;
      }
      if (!_isSuccessClaim(noteLower) &&
          (noteLower.contains('verify failed') || noteLower.contains('failed'))) {
        _finishUpdateSession(
          success: false,
          failMessage: note.isNotEmpty ? note : 'Communications update failed.',
        );
        return;
      }
    }

    if (started == null) return;
    final elapsed = DateTime.now().difference(started);

    if (!s.connected && !_loggedLinkDrop) {
      _loggedLinkDrop = true;
      _appendLog('Controller link dropped. Waiting for it to come back.');
    } else if (s.connected) {
      _loggedLinkDrop = false;
    }

    if (_sawDownloadProgress &&
        !_sawRebootPhase &&
        p < 0 &&
        s.connected &&
        !_isSuccessClaim(note)) {
      _finishUpdateSession(
        success: false,
        failMessage: note.isNotEmpty ? note : 'Update did not finish.',
      );
      return;
    }

    if (elapsed > _updateMaxDuration) {
      _finishUpdateSession(
        success: false,
        failMessage: 'Update timed out. Check firmware on the controller.',
      );
      return;
    }

    if (elapsed > _updateStartGrace &&
        !_sawDownloadProgress &&
        p < 0 &&
        s.connected) {
      _finishUpdateSession(
        success: false,
        failMessage:
            'No download progress from the controller. Stay on home Wi-Fi.',
      );
    }
  }

  void _onFirmwareActiveFlag() {
    if (!mounted) return;
    _ensureUpdateSessionFromLink();
  }

  void _ensureUpdateSessionFromLink() {
    if (!mounted || _updateSession) return;
    final s = widget.link.state.value;
    final terminal = firmwareNoteIsTerminal(s.fwUpdateNote);
    final step = firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote);
    // A shown result stays until Dismiss, unless the controller is plainly
    // still transferring. Then the screen follows the controller.
    if ((_updateSucceeded != null || _updateFailedMessage != null) &&
        !(step && _isTransferProgress(s))) {
      return;
    }
    final starting = widget.link.firmwareUpdateActive.value && !terminal && s.fwProgress < 0;
    if (!step && !starting) return;
    final which = _liveUpdateTarget(s.fwTarget);
    setState(() {
      _updateSession = true;
      _updateTarget = which;
      _controllerUpdate = which == 'both';
      _sawDownloadProgress = s.fwProgress >= 0 && s.fwProgress < 100;
      _sawRebootPhase = s.fwProgress >= 100;
      _updateSessionStarted ??= DateTime.now();
      _updateSucceeded = null;
      _updateFailedMessage = null;
      _resultTarget = '';
      _lastLoggedProgress = -2;
      _lastLoggedFwNote = '';
    });
    _armUpdateWatchdog();
  }

  void _onLiveState() {
    if (!mounted) return;
    final s = widget.link.state.value;
    if (_updateFailedMessage != null &&
        _versionsCaughtUp(s, allowEmptyPublished: _isSuccessClaim(s.fwUpdateNote))) {
      setState(() {
        _appendLogLine('Installed version matches the new version.');
        _updateFailedMessage = null;
        _updateSucceeded = true;
        _updateSession = false;
      });
      widget.link.firmwareUpdateActive.value = false;
      return;
    }
    _ensureUpdateSessionFromLink();
    if (!_updateSession) return;
    _evaluateUpdateSession(widget.link.state.value);
  }

  Future<void> _startControllerUpdate(BuildContext context, String target) async {
    final which = target == 'comms' || target == 'core' || target == 'both'
        ? target
        : 'both';
    final label = which == 'comms'
        ? 'Communications'
        : which == 'core'
            ? 'Core'
            : 'Firmware';
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Update Firmware'),
        content: Text(
          which == 'core'
              ? 'Communications is current. Core will update. Turn the cook off first.'
              : 'Communications updates first. Core updates after that only if it is behind. '
                  'Turn the cook off first.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Update')),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    final err = await widget.link.startGrillFirmwareUpdate(target: which);
    if (!context.mounted) return;
    if (err != null && err.isNotEmpty) {
      _appendLog('$label update did not start: $err');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    final ver = (which == 'comms'
            ? widget.link.updateCheck.value.commsVersion
            : widget.link.updateCheck.value.grillVersion)
        .trim();
    _appendLog('$label update started${ver.isNotEmpty ? ' ($ver)' : ''}.');
    setState(() {
      _updateSession = true;
      widget.link.firmwareUpdateActive.value = true;
      _sawRebootPhase = false;
      _sawDownloadProgress = false;
      _updateSessionStarted = DateTime.now();
      _updateTarget = which;
      _controllerUpdate = which == 'both';
      _targetFirmwareVersion = ver;
      _updateSucceeded = null;
      _updateFailedMessage = null;
      _resultTarget = '';
      _lastLoggedProgress = -2;
      _lastLoggedFwNote = '';
      _loggedLinkDrop = false;
      if (which == 'core') {
        _queuedCoreAfterComms = false;
      }
    });
    _armUpdateWatchdog();
  }

  void _dismissUpdateResult() {
    setState(() {
      _updateSucceeded = null;
      _updateFailedMessage = null;
      _resultTarget = '';
    });
  }

  Future<void> _onCheckForUpdates() async {
    setState(() {
      _checkingUpdates = true;
      _appendLogLine('Checking for updates.');
    });
    await widget.link.checkCloudVersions(refreshPortal: true);
    if (!mounted) return;
    final c = widget.link.updateCheck.value;
    final s = widget.link.state.value;
    setState(() {
      _checkingUpdates = false;
      _logFirmwareCheck(c, s);
    });
  }

  String _statusBanner(DeviceState s) {
    final note = s.fwUpdateNote.trim();
    if (_updateSession &&
        note.isNotEmpty &&
        !_isLinkStatusMessage(note) &&
        note.toLowerCase() != 'ready') {
      return firmwareSessionStatusLine(
        note: note,
        installingCore: _coreInstallUi(s),
        installingComms: _commsInstallUi(s),
        successConfirmed: _successConfirmed(s, note.toLowerCase()),
      );
    }
    if (!_updateSession) {
      if (_queuedCoreAfterComms && !_controllerUpdate) {
        return 'Communications updated. Start Core when ready.';
      }
      return '';
    }
    final img = _inferActiveFwImage(s);
    if (img == 'comms') return 'Updating Communications. Waiting for the controller.';
    if (img == 'core') return 'Updating Core. Waiting for the controller.';
    if (_updateTarget == 'comms') return 'Updating Communications. Waiting for the controller.';
    if (_updateTarget == 'core') return 'Updating Core. Waiting for the controller.';
    return 'Updating the controller. Waiting for status.';
  }

  String _liveUpdateTarget(String live) {
    if (live == 'comms' || live == 'core' || live == 'both') return live;
    return 'core';
  }

  bool _corePhase(DeviceState s) {
    if (_updateTarget == 'core') return true;
    if (_updateTarget == 'both') return s.fwTarget == 'core';
    return false;
  }

  _FirmwareCardStatus _cardForComms({
    required DeviceState s,
    required bool updateBusy,
  }) {
    if (_barOnComms(s) && _updateFailedMessage == null) {
      final pct = s.fwProgress.clamp(0, 100);
      final verifying = s.fwProgress == 100;
      final note = s.fwUpdateNote.trim();
      final shown = _isLinkStatusMessage(note) ? '' : note;
      return _FirmwareCardStatus(
        badge: 'Updating',
        badgeColor: MoreUi.statusBusy,
        progressFraction: verifying ? 1.0 : pct / 100.0,
        progressLabel: verifying ? 'Verifying' : '$pct%',
        indeterminateBar: false,
        subline: verifying ? 'Verifying Communications' : 'Updating Communications',
        warning: verifying ? null : _progressWarning(shown, indeterminate: false),
      );
    }
    if (!_updateSession &&
        _updateFailedMessage != null &&
        _resultTarget == 'comms') {
      return const _FirmwareCardStatus(
        badge: 'Failed',
        badgeColor: MoreUi.statusError,
        subline: 'Tap Check for updates to try again.',
      );
    }
    if (_updateSucceeded == true &&
        (_resultTarget == 'comms' || _resultTarget == 'both')) {
      return _FirmwareCardStatus(
        badge: 'Done',
        badgeColor: MoreUi.cyan,
      );
    }
    if (updateBusy && _commsInstallUi(s)) {
      return _FirmwareCardStatus(
        badge: 'Updating',
        badgeColor: MoreUi.statusBusy,
      );
    }
    return _FirmwareCardStatus(
      badge: 'Idle',
      badgeColor: MoreUi.muted,
    );
  }

  _FirmwareCardStatus _cardForCore({
    required DeviceState s,
    required bool updateBusy,
  }) {
    if (_barOnCore(s) && _updateFailedMessage == null) {
      final pct = s.fwProgress.clamp(0, 100);
      final verifying = s.fwProgress == 100;
      final note = s.fwUpdateNote.trim();
      final shown = _isLinkStatusMessage(note) ? '' : note;
      return _FirmwareCardStatus(
        badge: 'Updating',
        badgeColor: MoreUi.statusBusy,
        progressFraction: verifying ? 1.0 : pct / 100.0,
        progressLabel: verifying ? 'Verifying' : '$pct%',
        subline: verifying ? 'Verifying Core' : 'Updating Core',
        warning: verifying ? null : _coreUpdateCardWarning(shown),
      );
    }
    if (!_updateSession &&
        _updateFailedMessage != null &&
        _resultTarget == 'core') {
      return const _FirmwareCardStatus(
        badge: 'Failed',
        badgeColor: MoreUi.statusError,
        subline: 'Tap Check for updates to try again.',
      );
    }
    if (_updateSucceeded == true &&
        (_resultTarget == 'core' || _resultTarget == 'both')) {
      return _FirmwareCardStatus(
        badge: 'Done',
        badgeColor: MoreUi.cyan,
      );
    }
    if (updateBusy && (_updateTarget == 'comms' || (_updateTarget == 'both' && !_corePhase(s)))) {
      return _FirmwareCardStatus(
        badge: 'Waiting',
        badgeColor: MoreUi.muted,
        subline: 'Next — starts after Communications.',
      );
    }
    if (updateBusy && _corePhase(s)) {
      return _FirmwareCardStatus(
        badge: 'Updating',
        badgeColor: MoreUi.statusBusy,
      );
    }
    return _FirmwareCardStatus(
      badge: 'Idle',
      badgeColor: MoreUi.muted,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.link.state, widget.link.updateCheck]),
      builder: (context, _) {
        final s = widget.link.state.value;
        final check = widget.link.updateCheck.value;

        final fw = s.firmwareVersion.isEmpty
            ? '--'
            : firmwareVersionLabel(s.firmwareVersion, suffix: coreFwSuffix);
        final commsFw = s.commsFw.isEmpty
            ? '--'
            : firmwareVersionLabel(s.commsFw, suffix: commsFwSuffix);
        final latestApp = check.appVersion.isEmpty ? '--' : check.appVersion;
        final latestController = check.grillVersion.isEmpty
            ? '--'
            : firmwareVersionLabel(check.grillVersion, suffix: coreFwSuffix);
        final latestComms = check.commsVersion.isEmpty
            ? '--'
            : firmwareVersionLabel(check.commsVersion, suffix: commsFwSuffix);
        final updateBusy = _updateSession &&
            _updateSucceeded != true &&
            _updateFailedMessage == null;
        final banner = _statusBanner(s);

        final commsSt = _cardForComms(
          s: s,
          updateBusy: updateBusy,
        );
        final coreSt = _cardForCore(
          s: s,
          updateBusy: updateBusy,
        );

        String installingComms(DeviceState st, String fallback) {
          final live = st.fwInstallComms.trim();
          if (live.isNotEmpty) {
            return firmwareVersionLabel(live, suffix: commsFwSuffix);
          }
          return fallback;
        }

        String installingCore(DeviceState st, String fallback) {
          final live = st.fwInstallCore.trim();
          if (live.isNotEmpty) {
            return firmwareVersionLabel(live, suffix: coreFwSuffix);
          }
          return fallback;
        }

        final commsProgress = _barOnComms(s);
        final coreProgress = _barOnCore(s);
        final commsUpdating = _commsInstallUi(s);
        final coreUpdating = _coreInstallUi(s);

        return GxSettingsScaffold(
          path: const ['Settings', 'Utilities', 'Update firmware'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              FilledButton.icon(
                onPressed: (updateBusy || _checkingUpdates)
                    ? null
                    : () => unawaited(_onCheckForUpdates()),
                icon: _checkingUpdates
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 20),
                label: Text(_checkingUpdates ? 'Checking for updates' : 'Check for updates'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
              if (banner.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  banner,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: MoreUi.cyan,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_showCoreBlankBannerHint(s)) ...[
                const SizedBox(height: 6),
                Text(
                  _coreBlankPanelLine,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: MoreUi.muted,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ],
              if (s.fwCatChannel.trim().toLowerCase() == 'development') ...[
                const SizedBox(height: 12),
                Text(
                  'Channel: Development',
                  style: TextStyle(
                    color: MoreUi.statusBusy,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _FirmwareUpdateCard(
                title: 'Communications',
                installed: commsFw,
                targetNew: commsUpdating ? installingComms(s, latestComms) : latestComms,
                installedColumnTitle: commsUpdating ? 'Was' : 'Installed',
                newColumnTitle: commsUpdating ? 'Installing' : 'New',
                installedMuted: commsUpdating,
                status: commsSt,
                busy: commsProgress,
                progressFraction: commsSt.progressFraction,
                progressLabel: commsSt.progressLabel,
                indeterminateBar: commsSt.indeterminateBar,
              ),
              const SizedBox(height: 12),
              _FirmwareUpdateCard(
                title: 'Core',
                installed: fw,
                targetNew: coreUpdating ? installingCore(s, latestController) : latestController,
                installedColumnTitle: coreUpdating ? 'Was' : 'Installed',
                newColumnTitle: coreUpdating ? 'Installing' : 'New',
                installedMuted: coreUpdating,
                status: coreSt,
                busy: coreProgress,
                progressFraction: coreSt.progressFraction,
                progressLabel: coreSt.progressLabel,
                indeterminateBar: coreSt.indeterminateBar,
              ),
              if (_updateSucceeded == true &&
                  !firmwareStepActive(
                    fwProgress: s.fwProgress,
                    fwUpdateNote: s.fwUpdateNote,
                  ))
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Update complete. Controller is back online.',
                        style: TextStyle(
                          color: MoreUi.cyan,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      TextButton(
                        onPressed: _dismissUpdateResult,
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              if (_updateFailedMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _updateFailedMessage!,
                        style: const TextStyle(
                          color: Color(0xFFF472B6),
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      TextButton(
                        onPressed: _dismissUpdateResult,
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              if (!updateBusy && _updateSucceeded != true) ...[
                FilledButton(
                  onPressed: widget.link.capabilities.embedded ||
                          _chosenUpdateTarget(s, check) == null
                      ? null
                      : () => _startControllerUpdate(
                            context,
                            _chosenUpdateTarget(s, check)!,
                          ),
                  child: const Text('Update Firmware'),
                ),
                if (widget.link.capabilities.embedded)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Firmware updates from the Home Assistant panel are not enabled yet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: MoreUi.muted, fontSize: 13, height: 1.35),
                    ),
                  ),
              ],
              const SizedBox(height: 20),
              Text(
                'Activity',
                style: TextStyle(
                  color: MoreUi.text,
                  fontSize: MoreUi.section,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                decoration: BoxDecoration(
                  color: MoreUi.card,
                  borderRadius: BorderRadius.circular(MoreUi.groupRadius),
                  border: Border.all(color: MoreUi.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 3,
                      height: 18,
                      margin: const EdgeInsets.only(bottom: 8),
                      color: MoreUi.crumbBlue,
                    ),
                    if (_activityLog.isEmpty)
                      Text(
                        'No activity yet.',
                        style: TextStyle(color: MoreUi.muted, fontSize: MoreUi.caption),
                      )
                    else
                      ..._activityLog.map(
                        (line) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            line,
                            style: TextStyle(
                              color: MoreUi.text,
                              fontSize: MoreUi.caption,
                              height: 1.25,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              CstSettingsSection(
                header: 'App',
                children: [
                  CstSettingsRow(title: 'Installed', value: AppVersion.label),
                  CstSettingsRow(
                    showTopDivider: true,
                    title: 'Latest',
                    value: latestApp,
                  ),
                ],
              ),
              if (!_isAndroidApp && check.appUpdate && check.appUrl.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    onPressed: () => unawaited(
                      openPublishedAppUpdate(context, check.appUrl),
                    ),
                    child: const Text('Open TestFlight'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Single firmware component card (Communications or Core).
class _FirmwareUpdateCard extends StatelessWidget {
  const _FirmwareUpdateCard({
    required this.title,
    required this.installed,
    required this.targetNew,
    required this.status,
    required this.busy,
    this.progressFraction,
    this.progressLabel,
    this.indeterminateBar = false,
    this.installedColumnTitle = 'Installed',
    this.newColumnTitle = 'New',
    this.installedMuted = false,
  });

  final String title;
  final String installed;
  final String targetNew;
  final String installedColumnTitle;
  final String newColumnTitle;
  final bool installedMuted;
  final _FirmwareCardStatus status;
  final bool busy;
  final double? progressFraction;
  final String? progressLabel;
  final bool indeterminateBar;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: MoreUi.card,
        borderRadius: BorderRadius.circular(MoreUi.groupRadius),
        border: Border.all(color: MoreUi.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: MoreUi.text,
                    fontSize: MoreUi.tileTitle,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: MoreUi.field,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  status.badge,
                  style: TextStyle(
                    color: status.badgeColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      installedColumnTitle,
                      style: TextStyle(color: MoreUi.muted, fontSize: MoreUi.caption),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      installed,
                      style: TextStyle(
                        color: installedMuted ? MoreUi.muted : MoreUi.text,
                        fontSize: MoreUi.body,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      newColumnTitle,
                      style: TextStyle(
                        color: newColumnTitle == 'Installing' ? MoreUi.cyan : MoreUi.muted,
                        fontSize: MoreUi.caption,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      targetNew,
                      style: TextStyle(color: MoreUi.text, fontSize: MoreUi.body),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (busy && (progressFraction != null || indeterminateBar)) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  LinearProgressIndicator(
                    value: progressFraction,
                    minHeight: 28,
                    color: MoreUi.blue,
                    backgroundColor: const Color(0xFF52525B),
                  ),
                  if (progressLabel != null && progressLabel!.isNotEmpty)
                    Text(
                      progressLabel!,
                      style: const TextStyle(
                        color: Color(0xFFFAFAFA),
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (status.subline != null) ...[
            const SizedBox(height: 10),
            Text(
              status.subline!,
              style: TextStyle(
                color: MoreUi.text,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (status.warning != null) ...[
            const SizedBox(height: 4),
            Text(
              status.warning!,
              style: TextStyle(color: MoreUi.muted, fontSize: MoreUi.caption),
            ),
          ],
        ],
      ),
    );
  }
}

/// Ask for a new friendly name and send it to the controller.
Future<void> editControllerDisplayName(
  BuildContext context,
  EsphomeLink link,
  String current,
) async {
  final controller = TextEditingController(text: current == '--' ? '' : current);
  final saved = await showDialog<String>(
    context: context,
    useRootNavigator: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Controller name'),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLength: 32,
        decoration: const InputDecoration(
          hintText: 'Smoker #1',
          counterText: '',
        ),
        textCapitalization: TextCapitalization.words,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        TextButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (saved == null || !context.mounted) return;
  final nav = Navigator.of(context, rootNavigator: false);
  final waitRoute = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 16),
          Expanded(child: Text('Sending name to the controller…')),
        ],
      ),
    ),
  );
  unawaited(nav.push(waitRoute));
  await WidgetsBinding.instance.endOfFrame;
  String? err;
  try {
    err = await link.applyControllerDisplayName(saved);
  } finally {
    if (waitRoute.isActive) {
      nav.removeRoute(waitRoute);
    }
  }
  if (!context.mounted) return;
  if (err != null && err.isNotEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    return;
  }
  final portalWait = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 16),
          Expanded(child: Text('Sending the new name to the online portal…')),
        ],
      ),
    ),
  );
  unawaited(nav.push(portalWait));
  await WidgetsBinding.instance.endOfFrame;
  try {
    err = await link.waitForPortalRenameSync(saved);
  } finally {
    if (portalWait.isActive) {
      nav.removeRoute(portalWait);
    }
  }
  if (!context.mounted) return;
  if (err != null && err.isNotEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
  }
}

/// Opens the published iPhone update in TestFlight.
Future<void> openPublishedAppUpdate(
  BuildContext context,
  String url,
) async {
  final uri = Uri.tryParse(url.trim());
  final scheme = uri?.scheme.toLowerCase();
  if (uri == null || (scheme != 'https' && scheme != 'http')) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('App update link is not available.')),
    );
    return;
  }
  try {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the app update link.')),
      );
    }
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the app update link.')),
    );
  }
}

/// dart:io Platform throws on web (the HA panel), so never read it there.
bool get _isAndroidApp => !kIsWeb && Platform.isAndroid;

class SettingsAboutScreen extends StatefulWidget {
  const SettingsAboutScreen({super.key, required this.link});

  static const route = _Routes.about;

  final EsphomeLink link;

  @override
  State<SettingsAboutScreen> createState() => _SettingsAboutScreenState();
}

class _SettingsAboutScreenState extends State<SettingsAboutScreen> {
  UpdateCheck _app = UpdateCheck.empty;
  bool _loading = true;
  bool _appLookupFailed = false;
  bool _updateBusy = false;
  String? _downloadLine;
  HaIntegrationAbout _haAbout = HaIntegrationAbout.empty;

  String get _noAppPublishLine => _isAndroidApp
      ? 'No Android build is published.'
      : 'No TestFlight link is set.';

  String _appUpdateSubtitle() {
    final line = _downloadLine;
    if (line != null && line.isNotEmpty) return line;
    if (_loading && !_app.checked) return 'Checking...';
    if (_appLookupFailed) return 'Could not reach the update server.';
    final url = _app.appUrl.trim();
    if (url.isEmpty) return _noAppPublishLine;
    if (_app.appUpdate) {
      final v = _app.appVersion.trim();
      return v.isEmpty ? 'An update is available.' : 'Version $v is available.';
    }
    if (_installAhead) {
      final v = _app.appVersion.trim();
      return v.isEmpty
          ? 'Installed version is newer than the published app.'
          : 'Installed version is newer than $v.';
    }
    return 'This app is current.';
  }

  bool get _installAhead => appIsAhead(
        installedName: AppVersion.name,
        installedBuild: AppVersion.build,
        publishedName: _app.appVersion,
        publishedBuild: _app.appBuild,
      );

  Future<void> _loadAppCatalog() async {
    // The HA panel is served by the integration, not a store build, and the
    // portal blocks cross-origin reads from it. No phone-app update to check.
    if (kIsWeb) return;
    Map<String, dynamic>? latest;
    var lookupFailed = false;
    try {
      latest = await PortalApi().fetchAppLatest();
    } catch (_) {
      lookupFailed = true;
    }
    final app = updateCheckFrom(
      installedApp: AppVersion.name,
      installedBuild: AppVersion.build,
      installedGrill: '',
      hwRevision: '',
      platform: _isAndroidApp ? 'android' : 'ios',
      appLatest: latest,
    );
    if (!mounted) return;
    setState(() {
      _app = app;
      _appLookupFailed = lookupFailed;
    });
  }

  void _openAppUpdate() {
    if (_updateBusy) return;
    _updateBusy = true;
    unawaited(_openAppUpdateWork());
  }

  void _tell(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openAppUpdateWork() async {
    setState(() => _downloadLine = 'Checking...');
    try {
      await _loadAppCatalog();
      if (!mounted) return;
      if (_appLookupFailed) {
        _tell('Could not reach the update server.');
        return;
      }
      final url = _app.appUrl.trim();
      if (url.isEmpty) {
        _tell(_noAppPublishLine);
        return;
      }
      if (!_app.appUpdate) {
        _tell(
          _installAhead
              ? _appUpdateSubtitle()
              : 'You are already running the current version.',
        );
        return;
      }
      await openPublishedAppUpdate(context, url);
    } finally {
      _updateBusy = false;
      if (mounted) setState(() => _downloadLine = null);
    }
  }

  Future<void> _loadThenReport() async {
    await _loadAppCatalog();
    if (!mounted) return;
    final url = _app.appUrl.trim();
    final message = _appLookupFailed
        ? 'Could not reach the update server.'
        : url.isEmpty
            ? _noAppPublishLine
            : 'Version ready. Tap Update app again.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    await AppVersion.load();
    if (!mounted) return;
    setState(() {
      _loading = true;
      _downloadLine = null;
    });
    try {
      await _loadAppCatalog();
      if (kIsWeb) {
        try {
          final about = await widget.link.fetchIntegrationAbout(refresh: true);
          if (mounted) _haAbout = about;
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (!mounted) return;
    unawaited(widget.link.refreshSmokerNetworkInfo(force: true));
  }

  String _controllerWebTarget(DeviceState s) {
    final ip = s.wifiIp.trim();
    if (ip.isNotEmpty) return ip;
    return '--';
  }

  Future<void> _openPlayListing() async {
    const id = 'com.chainsmoker.cst1pot';
    final market = Uri.parse('market://details?id=$id');
    final web = Uri.parse(
      'https://play.google.com/store/apps/details?id=$id',
    );
    try {
      if (await launchUrl(market, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {}
    try {
      if (await launchUrl(web, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open Google Play.')),
    );
  }

  Future<void> _openControllerWebUi(DeviceState s) async {
    final ip = s.wifiIp.trim();
    if (ip.isEmpty) return;
    final uri = Uri.parse('http://$ip/');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the controller web page.')),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.link.state,
      builder: (context, _) {
        final s = widget.link.state.value;
        return GxSettingsScaffold(
          path: const ['Settings', 'About'],
          body: RefreshIndicator(
            onRefresh: _refresh,
            color: MoreUi.cyan,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                const Center(
                  child: ChainSmokerLogo(height: 140, width: 260),
                ),
                const SizedBox(height: 18),
                if (kIsWeb)
                  HaAboutIntegrationSection(
                    about: _haAbout,
                    panelVersion: AppVersion.label,
                  )
                else
                  CstSettingsSection(
                    header: 'App',
                    children: [
                      CstSettingsRow(
                        title: 'Version',
                        value: AppVersion.label,
                        valueOnNewLine: true,
                      ),
                      CstSettingsRow(
                        title: 'Build date',
                        value: AppVersion.buildDate,
                      ),
                      if (_isAndroidApp)
                        CstSettingsRow(
                          title: 'Check for updates',
                          showChevron: true,
                          onTap: _openPlayListing,
                        )
                      else
                        CstSettingsRow(
                          title: 'Update app',
                          subtitle: _appUpdateSubtitle(),
                          value: _app.appVersion.trim().isEmpty ? null : _app.appVersion,
                          showChevron: true,
                          onTap: _openAppUpdate,
                        ),
                    ],
                  ),
                CstSettingsSection(
                  header: 'Controller',
                  children: [
                    if (widget.link.capabilities.embedded) ...[
                      CstSettingsRow(
                        title: 'Controller web page',
                        subtitle: 'On-grill web UI (not the HA panel).',
                        value: _controllerWebTarget(s),
                        showChevron: _controllerWebTarget(s) != '--',
                        onTap: _controllerWebTarget(s) == '--'
                            ? null
                            : () => _openControllerWebUi(s),
                      ),
                    ],
                    CstSettingsRow(
                      title: 'Hardware',
                      value: AboutDiagnostics.controllerHardware(s),
                    ),
                    CstSettingsRow(
                      title: 'Installed firmware',
                      value: s.firmwareVersion.isEmpty ? '--' : s.firmwareVersion,
                      showChevron: true,
                      onTap: () => openSettingsFirmware(Navigator.of(context)),
                    ),
                    CstSettingsRow(
                      title: 'Wi-Fi network',
                      value: AboutDiagnostics.smokerWifiNetwork(s),
                    ),
                    CstSettingsRow(
                      title: 'Total Run Time',
                      value: formatRunHms(s.totalRunS),
                    ),
                  ],
                ),
                CstSettingsSection(
                  header: 'Error Stats',
                  children: [
                    CstSettingsRow(
                      title: 'Last RTD fault',
                      value: s.rtdLastFault.trim().isEmpty ? '--' : s.rtdLastFault,
                      valueOnNewLine: true,
                    ),
                    CstSettingsRow(
                      title: 'Current RTD status',
                      value: s.rtdStatus.trim().isEmpty ? '--' : s.rtdStatus,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
