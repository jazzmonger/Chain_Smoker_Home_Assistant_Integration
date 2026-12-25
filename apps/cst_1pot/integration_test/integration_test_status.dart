import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Headless integration tests show Flutter's "Test starting..." unless we pump UI.
Future<void> pumpIntegrationStatus(
  WidgetTester tester,
  String message,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF111111),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'CST 1-Pot test',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  message,
                  style: const TextStyle(color: Color(0xFF22D3EE), fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}
