import 'package:flutter/material.dart';

import '../about_diagnostics.dart';
import '../controller_registry.dart';
import '../cook_theme.dart';
import '../esphome_link.dart';
import '../more_ui.dart';
import 'connection_method_badge.dart';

/// Name + optional hostname for the active controller (multi-unit clarity).
class ActiveControllerPlate extends StatelessWidget {
  const ActiveControllerPlate({
    super.key,
    required this.name,
    required this.deviceId,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 6),
    this.cookTheme = false,
    this.centered = false,
    this.showDeviceId = true,
    this.useConnectedBadgeTypography = false,
    this.onChange,
  });

  final String name;
  final String deviceId;
  final EdgeInsets padding;
  final bool cookTheme;
  final bool centered;
  final bool showDeviceId;
  final bool useConnectedBadgeTypography;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final showId = showDeviceId &&
        deviceId.isNotEmpty &&
        name != deviceId &&
        name != '--';
    final titleColor = cookTheme ? CookTheme.fg : MoreUi.text;
    final titleStyle = useConnectedBadgeTypography
        ? CookHomeActiveLinkRail.badgeTextStyle(
            CookHomeActiveLinkRail.activeYellow,
          )
        : TextStyle(
            color: titleColor,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            height: 1.15,
          );
    Widget nameLine = Text(
      name,
      maxLines: useConnectedBadgeTypography ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centered ? TextAlign.center : TextAlign.left,
      style: titleStyle,
    );
    if (onChange != null) {
      nameLine = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: nameLine),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: cookTheme ? CookTheme.neon : MoreUi.blue,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(44, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onChange,
            child: const Text('Change'),
          ),
        ],
      );
    } else if (useConnectedBadgeTypography) {
      nameLine = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          border: Border.all(color: CookTheme.fg, width: 1),
          borderRadius: BorderRadius.circular(4),
        ),
        child: nameLine,
      );
      if (centered) {
        nameLine = Center(child: nameLine);
      }
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment:
            centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          nameLine,
          if (showId)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                deviceId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: centered ? TextAlign.center : TextAlign.left,
                style: TextStyle(
                  color: cookTheme ? CookTheme.muted : MoreUi.muted,
                  fontSize: 12,
                  height: 1.2,
                  fontFamily: 'Menlo',
                  fontFamilyFallback: const ['Courier', 'monospace'],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Live label from MQTT + phone profile.
class ActiveControllerPlateForLink extends StatelessWidget {
  const ActiveControllerPlateForLink({
    super.key,
    required this.link,
    this.padding,
    this.cookTheme = false,
    this.centered = false,
    this.showDeviceId = true,
    this.useConnectedBadgeTypography = false,
  });

  final EsphomeLink link;
  final EdgeInsets? padding;
  final bool cookTheme;
  final bool centered;
  final bool showDeviceId;
  final bool useConnectedBadgeTypography;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        link.state,
        ControllerRegistry.instance,
      ]),
      builder: (context, _) {
        final s = link.state.value;
        final profile = ControllerRegistry.instance.activeProfile;
        final name = AboutDiagnostics.controllerDisplayName(
          s,
          profileName: profile?.displayName,
        );
        final deviceId =
            ControllerRegistry.instance.activeDeviceId?.trim() ?? '';
        return ActiveControllerPlate(
          name: name,
          deviceId: deviceId,
          padding: padding ??
              (cookTheme
                  ? const EdgeInsets.fromLTRB(16, 6, 16, 4)
                  : const EdgeInsets.fromLTRB(16, 4, 16, 6)),
          cookTheme: cookTheme,
          centered: centered,
          showDeviceId: showDeviceId,
          useConnectedBadgeTypography: useConnectedBadgeTypography,
        );
      },
    );
  }
}
