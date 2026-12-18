import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../esphome_link.dart';
import '../firmware_catalog.dart';
import '../more_ui.dart';

/// Shows Core or Communications progress on every tab as soon as an update starts.
class GrillFirmwareProgressBanner extends StatelessWidget {
  const GrillFirmwareProgressBanner({super.key, required this.link});

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        link.state,
        link.firmwareUpdateActive,
      ]),
      builder: (context, _) {
        final s = link.state.value;
        final terminal = firmwareNoteIsTerminal(s.fwUpdateNote);
        final step = firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote);
        final starting = link.firmwareUpdateActive.value && !terminal && s.fwProgress < 0;
        if (!step && !starting) return const SizedBox.shrink();
        final which = s.fwTarget == 'comms'
            ? 'Communications'
            : (s.fwTarget == 'core' ? 'Core' : 'Communications');
        final p = s.fwProgress;
        final label = (step && p >= 0 && p < 100)
            ? 'Updating $which $p%'
            : (step && p == 100)
                ? 'Verifying $which'
                : 'Updating $which';
        return Material(
          color: const Color(0xFF0C1A24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Text(
              label,
              style: TextStyle(
                color: MoreUi.cyan,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Shown when a newer release is waiting: at app start, or when a firmware
/// notification arrives. Hidden for the whole time an update is running.
class GrillFirmwareAlertBanner extends StatelessWidget {
  const GrillFirmwareAlertBanner({super.key, required this.link});

  final EsphomeLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        link.grillFirmwareAlert,
        link.state,
        link.firmwareUpdateActive,
      ]),
      builder: (context, _) {
        final alert = link.grillFirmwareAlert.value;
        if (alert == null) return const SizedBox.shrink();
        final s = link.state.value;
        final updating = link.firmwareUpdateActive.value ||
            firmwareStepActive(fwProgress: s.fwProgress, fwUpdateNote: s.fwUpdateNote);
        if (updating) return const SizedBox.shrink();
        final installed = s.firmwareVersion.trim();
        if (installed.isNotEmpty &&
            !grillIsBehind(installed: installed, published: alert.version)) {
          return const SizedBox.shrink();
        }
        return Material(
          color: const Color(0xFF0C1A24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.system_update, color: MoreUi.cyan, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Firmware ${alert.version} is ready. Update now or skip this release.',
                    style: TextStyle(
                      color: CookTheme.fg,
                      fontSize: 14,
                      height: 1.35,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _skip(context),
                  child: const Text('Skip'),
                ),
                TextButton(
                  onPressed: () => _update(context),
                  child: const Text('Update'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _skip(BuildContext context) async {
    await link.completeGrillFirmwareAlert(startUpdate: false);
  }

  Future<void> _update(BuildContext context) async {
    final err = await link.completeGrillFirmwareAlert(startUpdate: true);
    if (!context.mounted) return;
    if (err != null && err.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }
}
