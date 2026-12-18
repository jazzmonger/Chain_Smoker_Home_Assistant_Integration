import 'package:flutter/material.dart';

import '../esphome_link.dart';
import '../more_ui.dart';

/// Shown whenever the phone is not on a live LAN session with the controller.
class LanConnectionBanner extends StatelessWidget {
  const LanConnectionBanner({super.key, required this.link, this.onTap});

  final EsphomeLink link;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: link.state,
      builder: (context, s, _) {
        // pathHandover: planned Wi-Fi <-> cellular switch; keep the cook screen quiet.
        // Hide only for a live MQTT session (BLE status alone is not a cook link).
        if (link.grillMqttLive || link.splitLanLive || s.pathHandover) {
          return const SizedBox.shrink();
        }
        final message = link.connectionBannerMessage;
        if (message.isEmpty) return const SizedBox.shrink();
        // The banner sits at the very bottom of the screen. Without SafeArea its
        // content was inside the iPhone home-indicator zone, where iOS claims
        // touches for the system swipe-up gesture, so taps never reached
        // InkWell. Content now sits above the indicator; the whole area
        // (including the inset) is one opaque tap target.
        return Material(
          color: const Color(0xFF1C1018),
          child: InkWell(
            onTap: onTap,
            child: SafeArea(
              top: false,
              left: false,
              right: false,
              child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFFF472B6),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      message,
                      style: const TextStyle(
                        color: Color(0xFFF472B6),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                      ),
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.chevron_right, color: MoreUi.muted, size: 20),
                  ],
                ],
              ),
              ),
            ),
          ),
        );
      },
    );
  }
}
