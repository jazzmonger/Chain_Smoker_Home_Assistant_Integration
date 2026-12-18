import 'package:flutter/material.dart';

import '../cook_theme.dart';

/// Bottom tabs. The selected tab uses the same blue as the current path chip.
class ShellBottomNav extends StatefulWidget {
  const ShellBottomNav({
    super.key,
    required this.index,
    required this.onSelected,
    this.disabled = const {},
    this.showHaTuningTab = false,
    this.showDemoBadge = false,
    this.tempsList = false,
    this.onTempsPresentation,
  });

  final int index;
  final ValueChanged<int> onSelected;
  /// Fifth tab (flask icon) for Home Assistant embed only — not on the phone app.
  final bool showHaTuningTab;
  /// When true, each tab label shows a DEMO chip (HA integration demos).
  final bool showDemoBadge;

  /// Temps is showing the reading list. The tab icon is a thermometer.
  final bool tempsList;

  /// Long-press on Temps picked Graphs (`false`) or List (`true`).
  final ValueChanged<bool>? onTempsPresentation;

  /// Tab indexes that stay visible and do not respond. The VPS live view
  /// disables Settings (index 3).
  final Set<int> disabled;

  @override
  State<ShellBottomNav> createState() => _ShellBottomNavState();
}

class _ShellBottomNavState extends State<ShellBottomNav> {
  static const _labels = ['Control', 'Temps', 'Recipes', 'Settings'];

  static const _icons = [
    Icons.local_fire_department_outlined,
    Icons.insights_outlined,
    Icons.menu_book_outlined,
    Icons.settings_outlined,
  ];

  static const _haTuningLabel = 'Tuning';
  static const _haTuningIcon = Icons.science_outlined;

  /// Margin from the physical bottom edge of the screen (see shell SafeArea).
  /// Android hides the system buttons until a swipe, so it uses the same 10 px.
  static const _bottomBufferPx = 10.0;

  OverlayEntry? _tempsMenu;

  List<String> get _effectiveLabels => widget.showHaTuningTab
      ? [..._labels, _haTuningLabel]
      : _labels;

  List<IconData> get _effectiveIcons {
    final icons = List<IconData>.from(_icons);
    if (widget.tempsList) icons[1] = Icons.thermostat;
    if (widget.showHaTuningTab) icons.add(_haTuningIcon);
    return icons;
  }

  @override
  void dispose() {
    _closeTempsMenu();
    super.dispose();
  }

  void _closeTempsMenu() {
    _tempsMenu?.remove();
    _tempsMenu = null;
  }

  void _openTempsMenu(BuildContext itemContext) {
    _closeTempsMenu();
    final box = itemContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    final itemSize = box.size;
    _tempsMenu = OverlayEntry(
      builder: (context) {
        const menuW = 148.0;
        final screenW = MediaQuery.sizeOf(context).width;
        final left = (origin.dx + itemSize.width / 2 - menuW / 2)
            .clamp(8.0, screenW - menuW - 8);
        final top = origin.dy - 96;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closeTempsMenu,
              ),
            ),
            Positioned(
              left: left,
              top: top < 8 ? 8 : top,
              width: menuW,
              child: Material(
                color: CookTheme.card,
                elevation: 8,
                borderRadius: BorderRadius.circular(10),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: CookTheme.shellBorder),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TempsMenuRow(
                        label: 'Graphs',
                        selected: !widget.tempsList,
                        onTap: () => _pickTemps(false),
                      ),
                      Divider(height: 1, color: CookTheme.shellBorder),
                      _TempsMenuRow(
                        label: 'List',
                        selected: widget.tempsList,
                        onTap: () => _pickTemps(true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    Overlay.of(itemContext).insert(_tempsMenu!);
  }

  void _pickTemps(bool list) {
    _closeTempsMenu();
    widget.onTempsPresentation?.call(list);
  }

  @override
  Widget build(BuildContext context) {
    final labels = _effectiveLabels;
    final icons = _effectiveIcons;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: CookTheme.card,
        border: Border(top: BorderSide(color: CookTheme.shellBorder, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, _bottomBufferPx),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: _NavItem(
                  label: labels[i],
                  icon: icons[i],
                  selected: widget.index == i && !widget.disabled.contains(i),
                  enabled: !widget.disabled.contains(i),
                  chevron: i == 1,
                  showDemoBadge: widget.showDemoBadge,
                  onTap: () => widget.onSelected(i),
                  onLongPress: i == 1 &&
                          widget.onTempsPresentation != null &&
                          !widget.disabled.contains(i)
                      ? _openTempsMenu
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TempsMenuRow extends StatelessWidget {
  const _TempsMenuRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: selected ? CookTheme.tint : CookTheme.fg,
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (selected)
              Icon(Icons.check, size: 18, color: CookTheme.tint),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.onLongPress,
    this.chevron = false,
    this.showDemoBadge = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final bool chevron;
  final VoidCallback onTap;
  final void Function(BuildContext itemContext)? onLongPress;
  final bool showDemoBadge;

  @override
  Widget build(BuildContext context) {
    final fg = !enabled
        ? CookTheme.muted.withValues(alpha: 0.35)
        : selected
            ? CookTheme.tint
            : CookTheme.muted;
    final iconColor = !enabled
        ? CookTheme.muted.withValues(alpha: 0.35)
        : selected
            ? CookTheme.pillOnText
            : CookTheme.muted;
    final showChevron = chevron && selected && enabled;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        onLongPress: enabled && onLongPress != null
            ? () => onLongPress!(context)
            : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: selected ? CookTheme.tint : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 24, color: iconColor),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  letterSpacing: -0.2,
                ),
              ),
              if (showChevron) ...[
                const SizedBox(height: 1),
                _TempsChevron(color: fg),
              ],
              if (showDemoBadge) ...[
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B82F6),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'DEMO',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 8,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TempsChevron extends StatelessWidget {
  const _TempsChevron({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 14,
      child: CustomPaint(painter: _TempsChevronPainter(color)),
    );
  }
}

class _TempsChevronPainter extends CustomPainter {
  _TempsChevronPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(2, 2.5)
      ..lineTo(size.width / 2, size.height - 2.5)
      ..lineTo(size.width - 2, 2.5);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TempsChevronPainter oldDelegate) =>
      oldDelegate.color != color;
}
