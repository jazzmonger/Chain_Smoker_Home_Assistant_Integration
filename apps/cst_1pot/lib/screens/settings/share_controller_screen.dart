import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../controller_join_uri.dart';
import '../../more_ui.dart';
import '../../widgets/cst_settings_list.dart';

/// Owner phone: QR stays on screen only while this page is open.
class ShareControllerScreen extends StatelessWidget {
  const ShareControllerScreen({
    super.key,
    required this.deviceId,
    required this.controllerName,
  });

  final String deviceId;
  final String controllerName;

  @override
  Widget build(BuildContext context) {
    final payload = ControllerJoinUri.encode(
      deviceId: deviceId,
      displayName: controllerName,
    );
    return GxSettingsScaffold(
      path: const ['Settings', 'My controllers', 'Share'],
      body: payload == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'This controller cannot be shared yet.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
              children: [
                Text(
                  controllerName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: MoreUi.text,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 24),
                Center(
                  child: ColoredBox(
                    color: const Color(0xFFFFFFFF),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: QrImageView(
                        data: payload,
                        size: 240,
                        backgroundColor: const Color(0xFFFFFFFF),
                        eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: Color(0xFF000000),
                        ),
                        dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: Color(0xFF000000),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'On the other phone, open Add controller and tap Scan a QR code. '
                  'That phone joins this controller on Wi-Fi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: MoreUi.muted, fontSize: 15, height: 1.35),
                ),
              ],
            ),
    );
  }
}
