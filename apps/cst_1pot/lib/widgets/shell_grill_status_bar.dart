import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../demo/demo_cook.dart';
import '../esphome_link.dart';
import '../grill_live_status.dart';

/// Panel status echo — sits above [ShellBottomNav] on every tab.
class ShellGrillStatusBar extends StatelessWidget {
  const ShellGrillStatusBar({
    super.key,
    required this.link,
    required this.demo,
    this.onTap,
  });

  final EsphomeLink link;
  final DemoCook demo;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: demo.running ? demo : link.state,
      builder: (context, _) {
        final raw = demo.running ? demo.state.statusMsg : link.homeStatusText;
        final text = GrillLiveStatus.cooldownClock(raw.trim());
        return DecoratedBox(
          decoration: BoxDecoration(
            color: CookTheme.statusBarBg,
            border: Border(
              top: BorderSide(color: CookTheme.statusBarBorder, width: 1),
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          text.isEmpty ? '—' : text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: CookTheme.statusBarText,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!link.viewOnly)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
                      tooltip: 'Refresh controller data',
                      onPressed: demo.running
                          ? null
                          : () async {
                              final msg = await link.refreshCloudNow();
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(msg)),
                              );
                            },
                      icon: Icon(
                        Icons.refresh,
                        size: 18,
                        color: demo.running ? CookTheme.muted : CookTheme.neon,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
