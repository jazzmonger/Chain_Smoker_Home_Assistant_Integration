import 'package:flutter/material.dart';

import 'connection_method_badge.dart';

/// Portal / cloud link badge on home (same layout as VPN / Wi-Fi / BLE).
class PortalCloudBadge extends StatelessWidget {
  const PortalCloudBadge({
    super.key,
    required this.visible,
    required this.linked,
  });

  final bool visible;
  final bool linked;

  static const linkedYellow = Color(0xFFEAB308);

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return PhoneLinkBadge(
      icon: Icons.cloud_outlined,
      label: 'Cloud',
      active: linked,
      activeColor: linkedYellow,
    );
  }
}
