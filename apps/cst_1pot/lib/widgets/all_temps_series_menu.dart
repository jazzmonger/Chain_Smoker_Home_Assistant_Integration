import 'package:flutter/material.dart';

import '../all_temps_palette.dart';
import '../all_temps_probe_identity.dart';
import '../cook_theme.dart';

/// + button that opens the series menu. The panel itself is painted by the
/// parent [Stack] via [AllTempsSeriesMenuPanel] so taps and setState stay
/// on one tree (no OverlayEntry).
class AllTempsSeriesMenuButton extends StatelessWidget {
  const AllTempsSeriesMenuButton({
    super.key,
    required this.open,
    required this.onPressed,
  });

  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: Container(
          width: _kPlusSize,
          height: _kPlusSize,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: CookTheme.card,
            shape: BoxShape.circle,
            border: Border.all(
              color: open ? CookTheme.neon : CookTheme.fg,
              width: 1.5,
            ),
          ),
          child: Icon(
            Icons.add,
            size: _kPlusIconSize,
            color: open ? CookTheme.neon : CookTheme.fg,
          ),
        ),
      ),
    );
  }
}

/// Series picker panel. Parent owns [inPalette] and open/close.
///
/// Top = on palette (pill shown). Bottom = available.
/// Tap top -> [onSetInPalette](key, false). Tap bottom -> (key, true).
class AllTempsSeriesMenuPanel extends StatelessWidget {
  const AllTempsSeriesMenuPanel({
    super.key,
    required this.rows,
    required this.inPalette,
    required this.onSetInPalette,
    this.alertOn = const {},
    this.onRenameInternal,
    this.onClose,
    this.onRefresh,
    this.refreshBusy = false,
    this.refreshLabel = 'Refresh from online portal',
    this.refreshBusyLabel = 'Refreshing online portal...',
  });

  final List<AllTempsPaletteRow> rows;
  final Set<String> inPalette;

  /// Series whose temperature alert switch is on.
  final Set<String> alertOn;
  final void Function(String key, bool inPalette) onSetInPalette;

  /// Long press on an internal jack (P1–P4).
  final void Function(String key)? onRenameInternal;

  /// "All Temps ^" at the top of the panel. Closes the picker.
  final VoidCallback? onClose;
  final VoidCallback? onRefresh;
  final bool refreshBusy;
  final String refreshLabel;
  final String refreshBusyLabel;

  static const _panelShadow = <BoxShadow>[
    BoxShadow(
      color: Color(0xCC000000),
      blurRadius: 32,
      spreadRadius: 0,
      offset: Offset(0, 16),
    ),
    BoxShadow(
      color: Color(0x99000000),
      blurRadius: 12,
      spreadRadius: -2,
      offset: Offset(0, 6),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final added = <AllTempsPaletteRow>[];
    final availableIntegration = <AllTempsPaletteRow>[];
    final availableInternal = <AllTempsPaletteRow>[];
    for (final row in rows) {
      if (AllTempsProbeIdentity.paletteContainsKey(inPalette, row.key)) {
        added.add(row);
      } else if (_integrationSource(row.source)) {
        availableIntegration.add(row);
      } else {
        availableInternal.add(row);
      }
    }
    final available = [...availableIntegration, ...availableInternal];

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: CookTheme.card,
          borderRadius: BorderRadius.circular(12),
          boxShadow: _panelShadow,
        ),
        clipBehavior: Clip.none,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AllTempsCloseHeader(onClose: onClose),
                _FadingMenuList(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.55,
                  children: [
                  for (final row in added)
                    _MenuRow(
                      key: ValueKey<String>(row.key),
                      label: row.label,
                      source: row.source,
                      reading: row.reading,
                      alert: alertOn.contains(row.key),
                      checked: true,
                      onPressed: () => onSetInPalette(row.key, false),
                      onLongPress: _renameFor(row.key),
                    ),
                  if (available.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(30, 10, 10, 2),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Add to list',
                          style: TextStyle(
                            color: Color(0xFF9AA8B6),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  for (final row in available)
                    _MenuRow(
                      key: ValueKey<String>(row.key),
                      label: row.label,
                      source: row.source,
                      reading: row.reading,
                      alert: alertOn.contains(row.key),
                      checked: false,
                      showPlus: true,
                      onPressed: () => onSetInPalette(row.key, true),
                      onLongPress: _renameFor(row.key),
                    ),
                  if (onRefresh != null) ...[
                    if (added.isNotEmpty || available.isNotEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Divider(height: 8, thickness: 1),
                      ),
                    _MenuRow(
                      key: const ValueKey<String>('refresh'),
                      label: refreshBusy ? refreshBusyLabel : refreshLabel,
                      checked: false,
                      onPressed: refreshBusy ? null : onRefresh,
                    ),
                  ],
                    ],
                ),
              ],
            ),
          ),
        ),
    );
  }

  static bool _integrationSource(String source) {
    return source == 'Meater' ||
        source == 'RFX' ||
        source == 'FireBoard' ||
        source == 'Typhur';
  }

  VoidCallback? _renameFor(String key) {
    final rename = onRenameInternal;
    if (rename == null) return null;
    return () => rename(key);
  }
}

/// Scrollable menu body. When rows continue past the window, the edge
/// fades into the card so the cut reads as "more below" instead of a
/// hard slice through the next row. The fade lifts once that edge is reached.
class _FadingMenuList extends StatefulWidget {
  const _FadingMenuList({
    required this.maxHeight,
    required this.children,
  });

  final double maxHeight;
  final List<Widget> children;

  @override
  State<_FadingMenuList> createState() => _FadingMenuListState();
}

class _FadingMenuListState extends State<_FadingMenuList> {
  final ScrollController _scroll = ScrollController();
  bool _moreAbove = false;
  bool _moreBelow = false;

  static const _fadePx = 36.0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_syncEdges);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdges());
  }

  @override
  void didUpdateWidget(covariant _FadingMenuList oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdges());
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncEdges);
    _scroll.dispose();
    super.dispose();
  }

  void _syncEdges() {
    if (!mounted || !_scroll.hasClients) return;
    final pos = _scroll.position;
    final above = pos.pixels > 0.5;
    final below = pos.maxScrollExtent - pos.pixels > 0.5;
    if (above == _moreAbove && below == _moreBelow) return;
    setState(() {
      _moreAbove = above;
      _moreBelow = below;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) {
          final h = rect.height <= 0 ? 1.0 : rect.height;
          final band = (_fadePx / h).clamp(0.0, 0.28);
          final topStop = _moreAbove ? band : 0.0;
          final bottomStop = _moreBelow ? (1 - band) : 1.0;
          return LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [
              Color(0x00000000),
              Color(0xFF000000),
              Color(0xFF000000),
              Color(0x00000000),
            ],
            stops: [0.0, topStop, bottomStop, 1.0],
          ).createShader(rect);
        },
        child: ListView(
          controller: _scroll,
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 4),
          children: widget.children,
        ),
      ),
    );
  }
}

class _AllTempsCloseHeader extends StatelessWidget {
  const _AllTempsCloseHeader({required this.onClose});

  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onClose,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              Text(
                'All Temps',
                style: TextStyle(
                  color: CookTheme.chamberYellow,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '^',
                style: TextStyle(
                  color: CookTheme.chamberYellow,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const double _kPlusSize = 36;
const double _kPlusIconSize = 28;

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    super.key,
    required this.label,
    required this.checked,
    required this.onPressed,
    this.source = '',
    this.reading = '',
    this.showPlus = false,
    this.alert = false,
    this.onLongPress,
  });

  final String label;
  final String source;
  final String reading;
  final bool checked;
  final bool showPlus;

  /// Red bell in the first character of the name. Alert switch is on.
  final bool alert;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final metaStyle = TextStyle(
      color: CookTheme.muted,
      fontSize: 11,
      fontWeight: FontWeight.w400,
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        onLongPress: onLongPress,
        child: Opacity(
          opacity: onPressed == null ? 0.45 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Icon(
                  checked ? Icons.check_box : Icons.check_box_outline_blank,
                  size: 14,
                  color: checked ? CookTheme.neon : CookTheme.muted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Row(
                    children: [
                      if (alert) ...[
                        const Icon(
                          Icons.notifications,
                          size: 16,
                          color: Color(0xFFEF4444),
                          shadows: [
                            Shadow(color: Color(0xCCEF4444), blurRadius: 6),
                          ],
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: CookTheme.fg,
                            fontSize: 11,
                            fontWeight:
                                checked ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (showPlus) ...[
                        const SizedBox(width: 6),
                        Text(
                          '+',
                          style: TextStyle(
                            color: CookTheme.secondaryLabel,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            height: 1,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (reading.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    reading,
                    maxLines: 1,
                    style: metaStyle,
                  ),
                ],
                if (source.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(
                    '($source)',
                    maxLines: 1,
                    style: metaStyle,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
