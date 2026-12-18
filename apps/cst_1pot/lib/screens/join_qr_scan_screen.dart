import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../widgets/onboarding/onboarding_theme.dart';

/// Camera page. Returns the first barcode text, or null if the user closes it.
class JoinQrScanScreen extends StatefulWidget {
  const JoinQrScanScreen({super.key});

  @override
  State<JoinQrScanScreen> createState() => _JoinQrScanScreenState();
}

class _JoinQrScanScreenState extends State<JoinQrScanScreen> {
  var _done = false;

  void _take(String? raw) {
    if (_done || !mounted) return;
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return;
    _done = true;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OnboardingTheme.bg,
      appBar: AppBar(
        backgroundColor: OnboardingTheme.bg,
        foregroundColor: OnboardingTheme.text,
        title: const Text('Scan a QR code'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: MobileScanner(
        onDetect: (capture) {
          for (final code in capture.barcodes) {
            final raw = code.rawValue;
            if (raw != null && raw.trim().isNotEmpty) {
              _take(raw);
              return;
            }
          }
        },
      ),
    );
  }
}
