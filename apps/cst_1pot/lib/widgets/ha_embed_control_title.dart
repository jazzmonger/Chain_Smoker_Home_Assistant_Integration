import 'package:flutter/material.dart';

import '../active_controller_scope.dart';
import '../controller_registry.dart';
import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import 'cook_chamber_graph.dart';

/// Read-only grill name on Control when the HA embed hides the picker.
class HaEmbeddedControlTitle extends StatelessWidget {
  const HaEmbeddedControlTitle({
    super.key,
    required this.link,
    required this.demo,
  });

  final EsphomeLink link;
  final DemoCook demo;

  String _label(ControllerRegistry? registry) {
    if (demo.running) return demo.controllerName;
    final live = link.state.value.smokerDisplayName.trim();
    if (live.isNotEmpty) return live;
    final n = registry?.activeProfile?.displayName?.trim() ?? '';
    if (n.isNotEmpty) return n;
    return 'Chain Smoker';
  }

  @override
  Widget build(BuildContext context) {
    final registry = ActiveControllerScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        registry,
        demo.running ? demo : link.state,
      ]),
      builder: (context, _) {
        final label = _label(registry);
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CookChamberGraphTitleStyle.text(color: CookTheme.fg),
          ),
        );
      },
    );
  }
}