import 'package:flutter/material.dart';

import '../cook_theme.dart';

class HaGrillRow {
  const HaGrillRow({
    required this.entryId,
    required this.displayName,
    required this.connected,
    this.loaded = true,
  });

  final String entryId;
  final String displayName;
  final bool connected;
  final bool loaded;
}

class HaGrillPickerScreen extends StatelessWidget {
  const HaGrillPickerScreen({
    super.key,
    required this.grills,
    required this.onPick,
  });

  final List<HaGrillRow> grills;
  final void Function(String entryId) onPick;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CookTheme.bgTop,
      appBar: AppBar(
        title: const Text('Choose controller'),
        backgroundColor: CookTheme.bgTop,
      ),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: grills.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final g = grills[i];
          return ListTile(
            tileColor: CookTheme.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            title: Text(g.displayName),
            subtitle: Text(
              !g.loaded
                  ? 'Starting up'
                  : g.connected
                      ? 'Connected'
                      : 'Offline',
            ),
            onTap: () => onPick(g.entryId),
          );
        },
      ),
    );
  }
}