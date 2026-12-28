import 'dart:async';

import 'package:flutter/material.dart';

import '../../about_diagnostics.dart';
import '../../app_setup_store.dart';
import '../../lan_host.dart';
import '../../cook_background_refresh.dart';
import '../../cook_theme.dart';
import '../../controller_registry.dart';
import '../../app_version.dart';
import '../../chamber_rtd_cal.dart';
import '../../temp_units.dart';
import '../../demo/demo_cook.dart';
import '../../devlog_uploader.dart';
import '../../esphome_link.dart';
import '../../phone_app_theme.dart';
import '../../phone_text_scale.dart';
import '../../grill_live_merge.dart';
import '../../grill_live_status.dart';
import '../../models/device_state.dart';
import '../../more_ui.dart';
import '../../notification_choices.dart';
import '../../widgets/cst_settings_list.dart';
import '../../widgets/settings_numeric_stepper.dart';
import '../../widgets/prime_dialog.dart';
import '../link_log_screen.dart';
import '../manual_ip_screen.dart';
import '../portal_account_screen.dart';
import 'settings_detail_screens.dart';
import 'settings_controllers_screen.dart';
import 'settings_nav.dart';
import 'settings_notifications_screen.dart';
import 'probe_cal_wizard.dart';
import '../../pellet_level_hw.dart';

/// Nested Settings routes for group drill-down (hub lists these collapsed).
abstract final class SettingsGroupRoutes {
  static const utilities = '/settings/group/utilities';
  static const demo = '/settings/group/demo';
  static const connection = '/settings/group/connection';
  static const beta = '/settings/group/beta';
  static const display = '/settings/group/display';
  static const cook = '/settings/group/cook';
  static const meatProbes = '/settings/group/meat-probes';

  static String titleFor(String route) {
    switch (route) {
      case utilities:
        return 'Utilities';
      case demo:
        return 'Demo Mode';
      case connection:
        return 'Connection';
      case beta:
        return 'Beta test';
      case display:
        return 'Display';
      case cook:
        return 'Cook';
      case meatProbes:
        return 'Meat probes';
      default:
        return 'Settings';
    }
  }
}

class SettingsGroupScreen extends StatelessWidget {
  const SettingsGroupScreen({
    super.key,
    required this.routeName,
    required this.link,
    required this.demo,
    required this.onReprovision,
    this.onClose,
  });

  final String routeName;
  final EsphomeLink link;
  final DemoCook demo;
  // The shell still passes this. Connection no longer opens Away from home.
  // ignore: unused_field
  final VoidCallback onReprovision;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final title = SettingsGroupRoutes.titleFor(routeName);
    return ListenableBuilder(
      listenable: Listenable.merge([
        link.state,
        link.commandPath,
        demo,
        DevlogUploader.instance,
        PhoneAppTheme.instance,
        PhoneFontSize.instance,
      ]),
      builder: (context, _) {
        final s = link.state.value;
        return GxSettingsScaffold(
          path: ['Settings', title],
          onRootBack: onClose,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              switch (routeName) {
                SettingsGroupRoutes.utilities => _UtilitiesGroup(
                    link: link,
                    demo: demo,
                  ),
                SettingsGroupRoutes.demo => _DemoGroup(
                    demo: demo,
                    s: s,
                    embedded: link.isEmbedded,
                    onClose: onClose,
                  ),
                SettingsGroupRoutes.connection => _ConnectionGroup(
                    link: link,
                    s: s,
                  ),
                SettingsGroupRoutes.beta => _BetaGroup(
                    link: link,
                    s: s,
                    demo: demo,
                  ),
                SettingsGroupRoutes.display => _DisplayGroup(s: s),
                SettingsGroupRoutes.cook => _CookGroup(link: link, s: s),
                SettingsGroupRoutes.meatProbes =>
                  _MeatProbesGroup(link: link, s: s, demo: demo),
                _ => const SizedBox.shrink(),
              },
            ],
          ),
        );
      },
    );
  }
}

class _UtilitiesGroup extends StatelessWidget {
  const _UtilitiesGroup({
    required this.link,
    required this.demo,
  });

  final EsphomeLink link;
  final DemoCook demo;

  Future<void> _tapPrime(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (demo.running) {
        if (demo.state.primeActive) {
          demo.cancelPrime();
          return;
        }
        final seconds = await showPrimeDurationDialog(context);
        if (seconds != null) demo.startPrime(seconds);
        return;
      }
      final s = link.state.value;
      if (s.primeActive) {
        await link.cancelPrime();
        return;
      }
      final seconds = await showPrimeDurationDialog(context);
      if (seconds != null) {
        await link.startPrime(seconds: seconds);
      }
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = link.state.value;
    final live = demo.running ? demo.state : s;
    final primeEnabled = demo.running || s.connected;
    return CstSettingsSection(
      children: [
        CstSettingsRow(
          title: live.primeActive ? 'Stop prime' : 'Prime',
          subtitle: 'Prime fire box (empty hopper).',
          value: live.primeActive ? 'Running' : 'Off',
          valueColor: live.primeActive ? MoreUi.cyan : null,
          enabled: primeEnabled,
          showChevron: !live.primeActive,
          onTap: primeEnabled ? () => _tapPrime(context) : null,
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Pellet level',
          value: pelletLevelStatus(demo.running ? demo.state : s),
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsPelletCalScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Update firmware',
          subtitle: 'Core and Communications updates from the portal.',
          showChevron: true,
          onTap: () => openSettingsFirmware(Navigator.of(context)),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Reset to factory defaults',
          subtitle: 'Clears the controller and this phone pairing.',
          showChevron: true,
          onTap: () => Navigator.of(context).pushNamed(
            SettingsFactoryResetScreen.route,
          ),
        ),
      ],
    );
  }
}

class _DemoGroup extends StatelessWidget {
  const _DemoGroup({
    required this.demo,
    required this.s,
    required this.embedded,
    this.onClose,
  });

  final DemoCook demo;
  final DeviceState s;
  final bool embedded;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final subtitle = embedded
        ? 'Simulated 18 h brisket. The point stalls near 165 F, the chamber '
            'then goes to 275 F, and the point finishes at 206 F. '
            'No cst/cmd or send_cmd is sent while this is on.'
        : 'Phone only. 18 hour brisket: lighting, then 225 F. The point '
            'reaches 165 F and stalls, then the chamber goes to 275 F and '
            'the point finishes at 206 F. The flat runs hotter than the tip. '
            'Arc, Heat, Smoke, fan, auger, and igniter stay live.';
    return CstSettingsSection(
      children: [
        CstSettingsRow(
          title: 'Demo cook',
          subtitle: subtitle,
          switchValue: demo.running,
          onSwitchChanged: (on) {
            if (on) {
              demo.start(setpointF: s.setpointF, mirror: s);
              onClose?.call();
            } else {
              demo.stop();
              if (!embedded) {
                unawaited(AppSetupStore.clearDemoWithoutGrill());
              }
            }
          },
        ),
      ],
    );
  }
}

String? _savedControllerIp() {
  final profile = ControllerRegistry.instance.activeProfile;
  final manual = profile?.manualLanIp?.trim() ?? '';
  if (LanHost.isIpv4(manual)) return manual;
  final discovered = profile?.discoveredLanIp?.trim() ?? '';
  if (LanHost.isIpv4(discovered)) return discovered;
  return null;
}

class _ConnectionGroup extends StatelessWidget {
  const _ConnectionGroup({
    required this.link,
    required this.s,
  });

  final EsphomeLink link;
  final DeviceState s;

  @override
  Widget build(BuildContext context) {
    final wifiStatus = link.wifiSummaryLabel(s);

    return CstSettingsSection(
      children: [
        CstSettingsRow(
          title: 'Wi-Fi',
          subtitle: 'Controller network on your LAN.',
          value: wifiStatus,
          valueColor: s.connected ? MoreUi.cyan : null,
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsWifiScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Controller address',
          subtitle: 'Type the controller address. Connects to that IP only.',
          value: _savedControllerIp() ??
              (s.wifiIp.isNotEmpty && !link.controllerIdentityMismatch
                  ? s.wifiIp
                  : 'Not set'),
          showChevron: true,
          onTap: () {
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => ManualIpScreen(
                  link: link,
                  path: const [
                    'Settings',
                    'Connection',
                    'Controller address',
                  ],
                ),
              ),
            );
          },
        ),
        _OnlinePortalSettingsRow(
          link: link,
          lanHostname: s.lanHostname,
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Send cook data to cloud',
          subtitle: link.commandPath.value.cloudNote.isNotEmpty
              ? link.commandPath.value.cloudNote
              : 'Requires Online portal sign-in. Telemetry after email is confirmed.',
          switchValue: link.commandPath.value.sendCookData,
          onSwitchChanged: (on) => unawaited(
            _setSendCookDataCloud(context, link: link, s: s, on: on),
          ),
        ),
        const CstSettingsRow(
          showTopDivider: true,
          title: 'Coming Soon',
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Bluetooth when Wi-Fi is down',
          subtitle:
              'Keep Bluetooth connected in range. Used only when Wi-Fi to the controller is down.',
          switchValue: link.commandPath.value.useBleForLocal,
          onSwitchChanged: (on) => link.setUseBleForLocal(on),
        ),
        ListenableBuilder(
          listenable: CookBackgroundRefresh.instance,
          builder: (context, _) {
            return CstSettingsRow(
              showTopDivider: true,
              title: 'Background refresh',
              subtitle:
                  'Refresh controller status about every 30 s while the app is in the background. On Android, a low-priority status notification may appear.',
              switchValue: CookBackgroundRefresh.instance.enabled,
              onSwitchChanged: (on) =>
                  unawaited(CookBackgroundRefresh.instance.setEnabled(on)),
            );
          },
        ),
      ],
    );
  }
}

class _BetaGroup extends StatelessWidget {
  const _BetaGroup({
    required this.link,
    required this.s,
    required this.demo,
  });

  final EsphomeLink link;
  final DeviceState s;
  final DemoCook demo;

  @override
  Widget build(BuildContext context) {
    return CstSettingsSection(
      footer: 'Tools for test builds.',
      children: [
        if (!demo.running)
          CstSettingsRow(
            title: 'Cook Diagnostics',
            subtitle:
                'On: Heat PID internals go to the cloud during a cook. Turns off after 24 hours.',
            switchValue: s.cookDiag,
            enabled: s.connected,
            onSwitchChanged: s.connected
                ? (on) => unawaited(link.setCookDiag(on))
                : null,
          ),
        CstSettingsRow(
          showTopDivider: !demo.running,
          title: 'Reset panel screen',
          subtitle:
              'Re-inits the display over SPI and redraws the UI. '
              'Use when the panel is blank but cook still works.',
          enabled: s.connected,
          onTap: s.connected
              ? () async {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  try {
                    await link.resetPanelScreen();
                    messenger?.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Panel screen reset sent to the controller.',
                        ),
                      ),
                    );
                  } catch (e) {
                    messenger?.showSnackBar(
                      SnackBar(content: Text(e.toString())),
                    );
                  }
                }
              : null,
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Link log',
          subtitle: 'MQTT messages and Bluetooth events.',
          showChevron: true,
          onTap: () {
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => const LinkLogScreen(
                  path: [
                    'Settings',
                    'Beta test',
                    'Link log',
                  ],
                ),
              ),
            );
          },
        ),
        ListenableBuilder(
          listenable: DevlogUploader.instance,
          builder: (context, _) {
            final up = DevlogUploader.instance;
            final ok = up.lastOk;
            return CstSettingsRow(
              showTopDivider: true,
              title: 'Send link log to server',
              subtitle: !up.available
                  ? 'Not in this build (no DEVLOG_TOKEN).'
                  : up.enabled
                  ? (up.lastError.isNotEmpty
                        ? 'Last send failed: ${up.lastError}'
                        : ok != null
                        ? 'Streaming to the 1-Pot portal.'
                        : 'Streams Link log to the 1-Pot portal.')
                  : 'Off.',
              switchValue: up.enabled,
              enabled: up.available,
              onSwitchChanged: up.available ? up.setEnabled : null,
            );
          },
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Active link',
          subtitle: 'Path carrying cook data now.',
          value: settingsActiveLinkText(s, wifi: link.wifiSummaryLabel(s)),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Controller identity',
          value: link.smokerHostSummary(s),
          valueOnNewLine: true,
          showChevron: true,
          onTap: () => Navigator.of(context).pushNamed(
            SettingsControllerIdentityScreen.route,
          ),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'MQTT statistics',
          subtitle: 'Session, broker, reconnects, and drops.',
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsMqttStatsScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Connection details',
          subtitle: 'Memory, link, and controller address.',
          showChevron: true,
          onTap: () => Navigator.of(context).pushNamed(
            SettingsConnectionDetailsScreen.route,
          ),
        ),
      ],
    );
  }
}

class _DisplayGroup extends StatelessWidget {
  const _DisplayGroup({required this.s});

  final DeviceState s;

  @override
  Widget build(BuildContext context) {
    final units = s.unitsFahrenheit ? 'Fahrenheit' : 'Celsius';
    final themeLabel = PhoneAppTheme.instance.colors.name;
    return ListenableBuilder(
      listenable: PhoneFontSize.instance,
      builder: (context, _) {
        return CstSettingsSection(
          children: [
        CstSettingsRow(
          title: 'Units',
          value: units,
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsUnitsScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Font size',
          subtitle: 'This phone app',
          value: PhoneFontSize.instance.label,
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsFontSizeScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Theme',
          subtitle: 'Phone app only',
          value: themeLabel,
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsThemeScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Childproof lock',
          value: s.childproofLockEnabled ? 'On' : 'Off',
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsChildproofScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Time zone',
          value: SettingsTimeZoneScreen.labelFor(s.tzId),
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsTimeZoneScreen.route),
        ),
          ],
        );
      },
    );
  }
}

class _CookGroup extends StatelessWidget {
  const _CookGroup({required this.link, required this.s});

  final EsphomeLink link;
  final DeviceState s;

  @override
  Widget build(BuildContext context) {
    final resumeRow = CstSettingsRow(
      title: 'Resume after power loss',
      subtitle: 'On: a cook starts again when power returns in time.',
      switchValue: s.resumePowerLoss,
      enabled: s.connected,
      onSwitchChanged: s.connected
          ? (on) => unawaited(_quiet(link.setResumePowerLoss(on)))
          : null,
    );
    return CstSettingsSection(
      children: [
        CstSettingsRow(
          title: 'Chamber calibration',
          value: ChamberRtdCal.formatUserDelta(
            s.chamberCalOffsetF,
            unitsFahrenheit: s.unitsFahrenheit,
          ),
          showChevron: true,
          onTap: () =>
              Navigator.of(context).pushNamed(SettingsChamberCalScreen.route),
        ),
        CstSettingsRow(
          showTopDivider: true,
          title: 'Firepot temperature sensor',
          subtitle: 'On: show firepot temp and light from that sensor.',
          value: s.firepotTc &&
                  GrillLiveStatus.firepotHasActualReading(s.firepotF)
              ? TempUnits.format(s.firepotF!, s.unitsFahrenheit)
              : null,
          switchValue: s.firepotTc,
          // Off stays available. On requires a live firepot reading, same as
          // the controller refusing firepot_tc when the probe is not reading.
          enabled: s.connected &&
              (s.firepotTc ||
                  GrillLiveStatus.firepotHasActualReading(s.firepotF)),
          onSwitchChanged: s.connected &&
                  (s.firepotTc ||
                      GrillLiveStatus.firepotHasActualReading(s.firepotF))
              ? (on) {
                  if (on &&
                      !GrillLiveStatus.firepotHasActualReading(s.firepotF)) {
                    return;
                  }
                  unawaited(link.setFirepotTc(on));
                }
              : null,
        ),
        if (s.firepotTc)
          CstSettingsRow(
            showTopDivider: true,
            title: 'Firepot relight temperature',
            value: TempUnits.format(s.relightF, s.unitsFahrenheit),
            showChevron: true,
            onTap: () =>
                Navigator.of(context).pushNamed(SettingsRelightScreen.route),
          ),
        if (s.firepotTc && s.resumePowerLoss)
          CstSettingsCluster(
            children: [
              resumeRow,
              CstSettingsRow(
                showTopDivider: true,
                title: 'Max time for resume',
                subtitle: 'Longest power loss a cook resumes after.',
                enabled: s.connected,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    settingsStepperButton(
                      context,
                      '-',
                      () => unawaited(_quiet(link.adjustResumeMaxS(-1))),
                    ),
                    settingsStepperCenter(
                      context,
                      text: '${s.resumeMaxS} s',
                      onTap: () => unawaited(
                        promptSettingsNumber(
                          context,
                          title: 'Max time for resume',
                          initialText: '${s.resumeMaxS}',
                          hint: '30 to 1800 s',
                          onSubmit: (n) async {
                            await link.setResumeMaxS(n.round());
                          },
                        ),
                      ),
                    ),
                    settingsStepperButton(
                      context,
                      '+',
                      () => unawaited(_quiet(link.adjustResumeMaxS(1))),
                    ),
                  ],
                ),
              ),
            ],
          )
        else if (s.firepotTc)
          resumeRow,
      ],
    );
  }

  /// The link already shows "didn't confirm" on the status line.
  static Future<void> _quiet(Future<void> f) async {
    try {
      await f;
    } catch (_) {}
  }
}

class _MeatProbesGroup extends StatelessWidget {
  const _MeatProbesGroup({
    required this.link,
    required this.s,
    required this.demo,
  });

  final EsphomeLink link;
  final DeviceState s;
  final DemoCook demo;

  DeviceState get _live => demo.running ? demo.state : s;

  void _setProbe({required int index, double? calF, int? profileId}) {
    if (demo.running) {
      final fields = <String, dynamic>{'meat_probe': index + 1};
      if (calF != null) fields['meat_probe_cal_f'] = calF;
      if (profileId != null) fields['meat_probe_profile'] = profileId;
      demo.applyDemoLinkFields(fields);
      return;
    }
    unawaited(link.setMeatProbe(index: index, calF: calF, profileId: profileId));
  }

  String _offsetLabel(double calF) {
    final shown = _live.unitsFahrenheit ? calF : calF * 5 / 9;
    final n = shown.round();
    final sign = n > 0 ? '+' : '';
    return '$sign$n ${TempUnits.suffix(s.unitsFahrenheit)}';
  }

  static String _probeReading(DeviceState live, int index) {
    final want = 'meat${index + 1}';
    for (final p in live.probesLocal.probes) {
      if (p.id.toLowerCase() != want) continue;
      final t = p.tempF;
      if (t == null || !t.isFinite) break;
      return TempUnits.format(t, live.unitsFahrenheit);
    }
    return '--';
  }

  @override
  Widget build(BuildContext context) {
    final live = _live;
    final cal = live.meatProbeCalF.length >= 4
        ? live.meatProbeCalF
        : const [0.0, 0.0, 0.0, 0.0];
    return Column(
      children: [
        CstSettingsSection(
      header: 'Four slots',
      footer:
          'The temperature is the live reading, including the offset. '
          'The offset is added to that probe, in 1 F steps. '
          'Probe type picks the thermistor curve.',
      children: [
        for (var i = 0; i < 4; i++)
          CstSettingsCluster(
            children: [
              CstSettingsRow(
                title: 'Meat probe ${i + 1}',
                value: _probeReading(live, i),
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Probe type',
                value: meatProbeProfileLabel(live, i),
                showChevron: true,
                onTap: () => _pickProbeType(context, i),
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Calibrate',
                showChevron: true,
                onTap: () => _openCal(context, i),
              ),
              CstSettingsRow(
                showTopDivider: true,
                title: 'Calibration',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    settingsStepperButton(
                      context,
                      '-',
                      () => _setProbe(index: i, calF: cal[i] - 1),
                    ),
                    settingsStepperCenter(
                      context,
                      text: _offsetLabel(cal[i]),
                      onTap: () {},
                    ),
                    settingsStepperButton(
                      context,
                      '+',
                      () => _setProbe(index: i, calF: cal[i] + 1),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    ),
        CstSettingsSection(
          header: 'Calibrated probes',
          footer: 'Rename a saved calibration. Calibrate from the probe row.',
          children: [
            for (var slot = 0; slot < 2; slot++)
              CstSettingsRow(
                showTopDivider: slot > 0,
                title: slot < live.meatCalNames.length && live.meatCalNames[slot].isNotEmpty
                    ? live.meatCalNames[slot]
                    : 'Custom ${slot + 1}',
                value: slot < live.meatCalUsed.length && live.meatCalUsed[slot] ? 'Calibrated' : 'Not calibrated',
                showChevron: true,
                onTap: () => _renameCal(context, slot),
              ),
          ],
        ),
        CstSettingsSection(
          header: 'Custom curves',
          footer:
              'A, B, and C are the Steinhart-Hart coefficients. '
              'Clear the name to remove a curve.',
          children: [
            for (var slot = 0; slot < 4; slot++)
              CstSettingsRow(
                showTopDivider: slot > 0,
                title: 'Curve ${slot + 1}',
                value: live.meatProbeCurves.length > slot && live.meatProbeCurves[slot].used
                    ? live.meatProbeCurves[slot].name
                    : 'Empty',
                showChevron: true,
                onTap: () => _editCurve(context, slot),
              ),
          ],
        ),
      ],
    );
  }

  void _openCal(BuildContext context, int index) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProbeCalWizard(
          link: link,
          probeIndex: index,
          demo: demo.running ? demo : null,
        ),
      ),
    );
  }

  Future<void> _pickProbeType(BuildContext context, int index) async {
    final shown = _live;
    final current = index < shown.meatProbeProfile.length ? shown.meatProbeProfile[index] : 0;
    final options = <int, String>{
      for (var i = 0; i < meatProbeBuiltinNames.length; i++) i: meatProbeBuiltinNames[i],
    };
    for (var slot = 0; slot < 2; slot++) {
      final name = slot < shown.meatCalNames.length && shown.meatCalNames[slot].isNotEmpty
          ? shown.meatCalNames[slot]
          : 'Custom ${slot + 1}';
      options[5 + slot] = name;
    }
    for (var slot = 0; slot < shown.meatProbeCurves.length; slot++) {
      final curve = shown.meatProbeCurves[slot];
      if (!curve.used) continue;
      options[7 + slot] = curve.name;
    }
    final openCal = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (ctx) => _ProbeTypePage(
          link: link,
          demo: demo.running ? demo : null,
          probeIndex: index,
          options: options,
          current: current,
        ),
      ),
    );
    if (openCal == true && context.mounted) {
      _openCal(context, index);
    }
  }

  Future<void> _renameCal(BuildContext context, int slot) async {
    final shown = _live;
    final current = slot < shown.meatCalNames.length && shown.meatCalNames[slot].isNotEmpty
        ? shown.meatCalNames[slot]
        : 'Custom ${slot + 1}';
    await renameMeatCalSlot(context, link, slot, current, demo: demo.running ? demo : null);
  }

  Future<void> _editCurve(BuildContext context, int slot) async {
    final current = slot < _live.meatProbeCurves.length ? _live.meatProbeCurves[slot] : const MeatProbeCurve();
    final name = TextEditingController(text: current.name);
    final a = TextEditingController(text: current.used ? current.a.toString() : '');
    final b = TextEditingController(text: current.used ? current.b.toString() : '');
    final c = TextEditingController(text: current.used ? current.c.toString() : '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text('Curve ${slot + 1}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
              TextField(
                controller: a,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'A'),
              ),
              TextField(
                controller: b,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'B'),
              ),
              TextField(
                controller: c,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: const InputDecoration(labelText: 'C'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        );
      },
    );
    if (saved != true) {
      name.dispose();
      a.dispose();
      b.dispose();
      c.dispose();
      return;
    }
    final av = double.tryParse(a.text.trim());
    final bv = double.tryParse(b.text.trim());
    final cv = double.tryParse(c.text.trim());
    final label = name.text.trim();
    name.dispose();
    a.dispose();
    b.dispose();
    c.dispose();
    if (label.isNotEmpty && (av == null || bv == null || cv == null)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('A, B, and C must be numbers')),
        );
      }
      return;
    }
    await link.setMeatProbeCurve(
      slot: slot,
      name: label,
      a: av ?? 0,
      b: bv ?? 0,
      c: cv ?? 0,
    );
  }
}

class _ProbeTypePage extends StatelessWidget {
  const _ProbeTypePage({
    required this.link,
    required this.probeIndex,
    required this.options,
    required this.current,
    this.demo,
  });

  final EsphomeLink link;
  final DemoCook? demo;
  final int probeIndex;
  final Map<int, String> options;
  final int current;

  @override
  Widget build(BuildContext context) {
    final demoCook = demo;
    return ListenableBuilder(
      listenable: demoCook == null
          ? link.state
          : Listenable.merge([link.state, demoCook]),
      builder: (context, _) {
        final live = demoCook != null && demoCook.running
            ? demoCook.state
            : link.state.value;
        final selected = probeIndex < live.meatProbeProfile.length
            ? live.meatProbeProfile[probeIndex]
            : current;
        final entries = options.entries.toList();
        String titleFor(int id, String fallback) {
          final slot = id - 5;
          if (slot == 0 || slot == 1) {
            if (slot < live.meatCalNames.length &&
                live.meatCalNames[slot].trim().isNotEmpty) {
              return live.meatCalNames[slot];
            }
          }
          return fallback;
        }

        void select(int id) {
          final calSlot = id - 5;
          if (calSlot == 0 || calSlot == 1) {
            final used = calSlot < live.meatCalUsed.length && live.meatCalUsed[calSlot];
            if (!used) {
              Navigator.pop(context, true);
              return;
            }
          }
          if (demoCook != null && demoCook.running) {
            demoCook.applyDemoLinkFields({
              'meat_probe': probeIndex + 1,
              'meat_probe_profile': id,
            });
            return;
          }
          unawaited(() async {
            try {
              await link.setMeatProbe(index: probeIndex, profileId: id);
            } catch (_) {}
          }());
        }

        Future<void> renameSlot(int slot) async {
          final current = slot < live.meatCalNames.length &&
                  live.meatCalNames[slot].trim().isNotEmpty
              ? live.meatCalNames[slot]
              : 'Custom ${slot + 1}';
          await renameMeatCalSlot(
            context,
            link,
            slot,
            current,
            demo: demoCook != null && demoCook.running ? demoCook : null,
          );
        }

        void modifySlot() {
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => ProbeCalWizard(
                link: link,
                probeIndex: probeIndex,
                demo: demoCook != null && demoCook.running ? demoCook : null,
              ),
            ),
          );
        }

        return GxSettingsScaffold(
          path: const ['Settings', 'Meat probes', 'Probe type'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFFEAB308), width: 1.5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Text(
                      _MeatProbesGroup._probeReading(live, probeIndex),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFEAB308),
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              CstSettingsSection(
                children: [
                  for (var i = 0; i < entries.length; i++)
                    if (entries[i].key == 5 || entries[i].key == 6)
                      _CalSlotSwipe(
                        onTap: () => select(entries[i].key),
                        onLongPress: () => unawaited(renameSlot(entries[i].key - 5)),
                        onRename: () => unawaited(renameSlot(entries[i].key - 5)),
                        onModify: modifySlot,
                        child: CstSettingsRow(
                          title: titleFor(entries[i].key, entries[i].value),
                          trailing: entries[i].key == selected
                              ? Icon(Icons.check, color: CookTheme.tint)
                              : null,
                        ),
                      )
                    else
                      CstSettingsRow(
                        title: entries[i].value,
                        trailing: entries[i].key == selected
                            ? Icon(Icons.check, color: CookTheme.tint)
                            : null,
                        onTap: () => select(entries[i].key),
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

Future<void> renameMeatCalSlot(
  BuildContext context,
  EsphomeLink link,
  int slot,
  String current, {
  DemoCook? demo,
}) async {
  final name = TextEditingController(text: current);
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: Text(current),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      );
    },
  );
  final label = name.text.trim();
  name.dispose();
  if (saved != true || !context.mounted) return;
  if (label.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Enter a name.')),
    );
    return;
  }
  if (label.length > 15) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('That name is too long. Use 15 characters or fewer.')),
    );
    return;
  }
  if (demo != null && demo.running) {
    demo.applyDemoLinkFields({'meat_cal_name': label, 'slot': slot});
    return;
  }
  await link.setMeatCalName(slot: slot, name: label);
}

/// Left swipe on Custom 1 or Custom 2 reveals Rename and Modify.
class _CalSlotSwipe extends StatefulWidget {
  const _CalSlotSwipe({
    required this.child,
    required this.onTap,
    required this.onLongPress,
    required this.onRename,
    required this.onModify,
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRename;
  final VoidCallback onModify;

  @override
  State<_CalSlotSwipe> createState() => _CalSlotSwipeState();
}

class _CalSlotSwipeState extends State<_CalSlotSwipe> {
  static const _open = -176.0;
  double _dx = 0;

  void _set(double next) {
    final clamped = next.clamp(_open, 0.0);
    if (clamped == _dx) return;
    setState(() => _dx = clamped);
  }

  void _close() => _set(0);

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: Row(
            children: [
              const Spacer(),
              _CalSwipePill(
                label: 'Rename',
                color: const Color(0xFF22D3EE),
                foreground: Colors.black,
                onPressed: () {
                  _close();
                  widget.onRename();
                },
              ),
              _CalSwipePill(
                label: 'Modify',
                color: const Color(0xFF3B82F6),
                foreground: Colors.white,
                onPressed: () {
                  _close();
                  widget.onModify();
                },
              ),
            ],
          ),
        ),
        GestureDetector(
          onHorizontalDragUpdate: (details) => _set(_dx + details.delta.dx),
          onHorizontalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            if (velocity < -250 || _dx < _open / 2) {
              _set(_open);
            } else {
              _close();
            }
          },
          onLongPress: widget.onLongPress,
          onTap: () {
            if (_dx != 0) {
              _close();
              return;
            }
            widget.onTap();
          },
          child: Transform.translate(
            offset: Offset(_dx, 0),
            child: ColoredBox(color: MoreUi.card, child: widget.child),
          ),
        ),
      ],
    );
  }
}

class _CalSwipePill extends StatelessWidget {
  const _CalSwipePill({
    required this.label,
    required this.color,
    required this.foreground,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final Color foreground;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 88,
      child: Material(
        color: color,
        child: InkWell(
          onTap: onPressed,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _setSendCookDataCloud(
  BuildContext context, {
  required EsphomeLink link,
  required DeviceState s,
  required bool on,
}) async {
  if (!on) {
    await link.setSendCookData(false);
    return;
  }
  if (await link.sendCookDataEnableBlockReason() != null) {
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PortalAccountScreen(
          link: link,
          hostnameHint: s.lanHostname.isNotEmpty ? s.lanHostname : link.host,
          grillLanHostname: s.lanHostname,
          onPortalAccountChanged: link.refreshPortalLinkFlags,
          popOnVerifiedSignIn: true,
          path: const [
            'Settings',
            'Connection',
            'Online portal',
          ],
        ),
      ),
    );
    await link.refreshEmailVerifiedFromPortal();
    if (!context.mounted) return;
  }
  if (await link.sendCookDataEnableBlockReason() == null) {
    await link.setSendCookData(true);
  }
}

class _OnlinePortalSettingsRow extends StatefulWidget {
  const _OnlinePortalSettingsRow({
    required this.link,
    required this.lanHostname,
  });

  final EsphomeLink link;
  final String lanHostname;

  @override
  State<_OnlinePortalSettingsRow> createState() => _OnlinePortalSettingsRowState();
}

class _OnlinePortalSettingsRowState extends State<_OnlinePortalSettingsRow> {
  String _value = '…';

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final v = await AppSetupStore.portalHubStatusLine();
    if (mounted) setState(() => _value = v);
  }

  Future<void> _openPortal() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PortalAccountScreen(
          link: widget.link,
          hostnameHint: widget.lanHostname.isNotEmpty
              ? widget.lanHostname
              : widget.link.host,
          grillLanHostname: widget.lanHostname,
          onPortalAccountChanged: widget.link.refreshPortalLinkFlags,
          path: const [
            'Settings',
            'Connection',
            'Online portal',
          ],
        ),
      ),
    );
    await widget.link.refreshEmailVerifiedFromPortal();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final ok = _value == 'Signed in';
    final failed = _value == 'Sign-in failed';
    return CstSettingsRow(
      showTopDivider: true,
      title: 'Online portal',
      subtitle: 'Optional. Cloud cook history only (not remote VPN).',
      value: _value,
      valueColor: ok
          ? MoreUi.cyan
          : (failed ? const Color(0xFFF472B6) : null),
      showChevron: true,
      onTap: () => unawaited(_openPortal()),
    );
  }
}

String settingsActiveLinkText(DeviceState s, {String wifi = ''}) {
  final target = s.activeTarget.trim();
  String withTarget(String name) => target.isEmpty ? name : '$name $target';
  switch (s.activePath) {
    case 'ble':
      return withTarget('Bluetooth');
    case 'lan':
      if (wifi.isNotEmpty && wifi != 'Not linked' && wifi != 'Connected') {
        return 'Wi-Fi $wifi';
      }
      return withTarget('Wi-Fi');
    case 'vpn':
      return withTarget('VPN');
    case 'cloud':
      return 'Cloud';
  }
  return s.pathHandover ? 'Switching…' : 'Not connected';
}

/// Short status line for the collapsed Settings hub group row.
String settingsGroupHubSummary(
  String route,
  DeviceState s,
  EsphomeLink link, {
  bool demoRunning = false,
  bool phoneThemeDark = true,
}) {
  switch (route) {
    case SettingsGroupRoutes.utilities:
      if (s.primeActive) return 'Prime running';
      return 'Firmware';
    case SettingsGroupRoutes.demo:
      return demoRunning ? 'On' : 'Off';
    case SettingsGroupRoutes.connection:
      if (s.phoneTunnelUp) return 'Phone VPN up';
      if (s.tailnetLinked && s.connected) return 'Cook on tailnet';
      if (link.commandPath.value.sendCookData) return 'Cloud upload on';
      return 'Wi-Fi & cloud';
    case SettingsGroupRoutes.beta:
      return 'Test tools';
    case SettingsGroupRoutes.display:
      final theme = phoneThemeDark ? 'Dark' : 'Light';
      final units = s.unitsFahrenheit ? 'F' : 'C';
      final lock = s.childproofLockEnabled ? ' · Lock' : '';
      return '$units · $theme$lock';
    case SettingsGroupRoutes.cook:
      if (s.firepotTc) {
        return 'Relight ${TempUnits.format(s.relightF, s.unitsFahrenheit)}';
      }
      return 'Chamber';
    case SettingsGroupRoutes.meatProbes:
      var n = 0;
      for (final p in s.probesLocal.probes) {
        final id = p.id.toLowerCase();
        if (!id.startsWith('meat')) continue;
        final t = p.tempF;
        if (t != null && t.isFinite) n++;
      }
      if (n == 0) return 'None';
      if (n == 1) return '1 reading';
      return '$n readings';
    default:
      return '';
  }
}

/// Status line for Settings hub rows (groups and direct detail screens).
String settingsHubRowSummary(
  String route,
  DeviceState s,
  EsphomeLink link, {
  bool demoRunning = false,
  bool phoneThemeDark = true,
}) {
  if (route == SettingsPelletCalScreen.route) {
    return pelletLevelStatus(s);
  }
  if (route == SettingsFirmwareScreen.route) {
    final fw = s.firmwareVersion.isEmpty ? '--' : s.firmwareVersion;
    return 'Core $fw';
  }
  if (route == SettingsAboutScreen.route) {
    return AppVersion.label;
  }
  if (route == SettingsNotificationsScreen.route) {
    return NotificationChoices.instance.summary(
      fireOutAvailable: s.firepotTc,
      pelletAvailable: pelletLevelHardwareAvailableFor(s),
    );
  }
  if (route == SettingsControllersScreen.route) {
    final n = ControllerRegistry.instance.profiles.length;
    if (n == 0) return 'None paired';
    return n == 1 ? '1 on phone' : '$n on phone';
  }
  return settingsGroupHubSummary(
    route,
    s,
    link,
    demoRunning: demoRunning,
    phoneThemeDark: phoneThemeDark,
  );
}

/// MQTT counters lifted off the Wi-Fi page. Beta test only.
class SettingsMqttStatsScreen extends StatelessWidget {
  const SettingsMqttStatsScreen({super.key, required this.link});

  static const route = '/settings/mqtt-stats';

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([link.state, link.mqttStatsTick]),
      builder: (context, _) {
        return GxSettingsScaffold(
          path: const ['Settings', 'Beta test', 'MQTT statistics'],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              CstSettingsSection(
                footer:
                    'The phone keeps the stored controller IP. If the broker drops the session, it redials that IP, then looks up mDNS once.',
                children: [
                  CstSettingsRow(
                    title: 'Session',
                    value: link.mqttSessionUp ? 'Up' : 'Down',
                    connected: link.mqttSessionUp,
                  ),
                  CstSettingsRow(
                    title: 'Broker',
                    value: link.mqttBrokerLabel,
                  ),
                  CstSettingsRow(
                    title: 'Reconnects',
                    value: '${link.mqttReconnects}',
                  ),
                  CstSettingsRow(
                    title: 'Server drops',
                    value: '${link.mqttSessionDrops}',
                  ),
                  CstSettingsRow(
                    title: 'Last',
                    value: link.mqttLastNote,
                  ),
                  CstSettingsRow(
                    title: 'Reset statistics',
                    onTap: link.resetMqttStats,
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

/// About connection dump, plus memory and the address lines.
class SettingsConnectionDetailsScreen extends StatefulWidget {
  const SettingsConnectionDetailsScreen({super.key, required this.link});

  static const route = '/settings/connection-details';

  final EsphomeLink link;

  @override
  State<SettingsConnectionDetailsScreen> createState() =>
      _SettingsConnectionDetailsScreenState();
}

class _SettingsConnectionDetailsScreenState
    extends State<SettingsConnectionDetailsScreen> {
  String _memory = '...';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMemory());
  }

  Future<void> _loadMemory() async {
    final mq = MediaQuery.of(context);
    final locale = Localizations.localeOf(context).toString();
    final snap = await AboutDiagnostics.collect(
      logicalSize: mq.size,
      localeName: locale,
    );
    if (!mounted) return;
    setState(() => _memory = snap.memoryUsed);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.link.state,
      builder: (context, _) {
        final s = widget.link.state.value;
        final link = widget.link;
        return GxSettingsScaffold(
          path: const ['Settings', 'Beta test', 'Connection details'],
          body: RefreshIndicator(
            onRefresh: _loadMemory,
            color: MoreUi.cyan,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                CstSettingsSection(
                  header: 'App',
                  footer: 'Pull down to refresh memory.',
                  children: [
                    CstSettingsRow(title: 'Memory used', value: _memory),
                  ],
                ),
                CstSettingsSection(
                  header: 'Controller',
                  children: [
                    CstSettingsRow(
                      title: 'IP address',
                      value: AboutDiagnostics.smokerIp(s),
                    ),
                    CstSettingsRow(
                      title: 'Hostname',
                      value: AboutDiagnostics.smokerHostname(
                        s,
                        savedConnectHost: link.host,
                      ),
                      valueOnNewLine: true,
                    ),
                  ],
                ),
                CstSettingsSection(
                  header: 'Connection',
                  children: [
                    CstSettingsRow(
                      title: 'Link',
                      value: s.linkLabel.isEmpty ? '--' : s.linkLabel,
                    ),
                    CstSettingsRow(
                      title: 'LAN session',
                      value: AboutDiagnostics.yesNo(s.connected),
                    ),
                    CstSettingsRow(
                      title: 'Phone LAN linked',
                      value: AboutDiagnostics.yesNo(s.phoneLanLinked),
                    ),
                    CstSettingsRow(
                      title: 'Cloud MQTT',
                      value: AboutDiagnostics.yesNo(s.cloudConnected),
                    ),
                    CstSettingsRow(
                      title: 'BLE client',
                      value: AboutDiagnostics.yesNo(s.bleClientLinked),
                    ),
                    CstSettingsRow(
                      title: 'Waiting controller ACK',
                      value: AboutDiagnostics.yesNo(s.waitingSmokerAck),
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
