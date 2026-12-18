import 'package:flutter/material.dart';

import '../ha/ha_frontend_nav.dart';
import '../ha/ha_integration_about.dart';
import '../widgets/cst_settings_list.dart';

/// HA panel About: integration version from the manifest, plus an Update
/// button when GitHub has a newer release.
class HaAboutIntegrationSection extends StatelessWidget {
  const HaAboutIntegrationSection({
    super.key,
    required this.about,
    this.panelVersion = '',
    this.onUpdate,
  });

  final HaIntegrationAbout about;
  final String panelVersion;

  /// Tests can intercept navigation. The live panel goes to [about.updatePath].
  final ValueChanged<String>? onUpdate;

  static const updateButtonKey = Key('ha-about-update');

  void _openUpdate() {
    final path = about.updatePath.trim();
    if (path.isEmpty) return;
    if (onUpdate != null) {
      onUpdate!(path);
      return;
    }
    navigateHaFrontend(path);
  }

  @override
  Widget build(BuildContext context) {
    final installed = about.installed.trim().isEmpty ? '--' : about.installed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CstSettingsSection(
          header: 'Home Assistant',
          children: [
            CstSettingsRow(
              title: 'Home Assistant Integration Version',
              value: installed,
              valueOnNewLine: true,
              subtitle: about.updateAvailable && about.latest.isNotEmpty
                  ? 'Version ${about.latest} is available.'
                  : null,
            ),
            if (panelVersion.trim().isNotEmpty)
              CstSettingsRow(
                title: 'Panel',
                value: panelVersion.trim(),
              ),
          ],
        ),
        if (about.updateAvailable && about.updatePath.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton(
              key: updateButtonKey,
              onPressed: _openUpdate,
              child: const Text('Update'),
            ),
          ),
      ],
    );
  }
}