import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../phone_text_scale.dart';

/// Temps tab: on-grill probe row (phone + HA panel share this string).
const String kTempsOnGrillProbesSectionTitle =
    'PROBES (Click-Hold button for options)';

/// Horizontal probe or integration row.
///
/// One or two pills that fit stay put. More than two, or a row that does not
/// fit, scrolls with about 2.5 pills visible and a peek of the next one.
class TempsProbeCarousel extends StatefulWidget {
  const TempsProbeCarousel({
    super.key,
    required this.title,
    required this.children,
    this.fitMinWidth,
  });

  final String title;
  final List<Widget> children;

  /// HA panel: share the row equally while every tile keeps at least this
  /// width. Scroll only when they cannot all fit. Null keeps the phone row.
  final double? fitMinWidth;

  @override
  State<TempsProbeCarousel> createState() => _TempsProbeCarouselState();
}

class _TempsProbeCarouselState extends State<TempsProbeCarousel> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (widget.children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width < 40) return const SizedBox.shrink();
        const gap = 8.0;
        final count = widget.children.length;
        final fit = widget.fitMinWidth;
        late final double pillW;
        late final bool scroll;
        if (fit != null) {
          final need = count * fit + (count - 1) * gap;
          scroll = need > width + 0.5;
          pillW = scroll ? fit : (width - (count - 1) * gap) / count;
        } else {
          pillW = ((width - gap) / 2.5).clamp(108.0, width);
          final w = count * pillW + (count - 1) * gap;
          scroll = count > 2 || w > width + 0.5;
        }
        final contentW = count * pillW + (count - 1) * gap;
        final row = Row(
          children: [
            for (var i = 0; i < count; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              SizedBox(width: pillW, child: widget.children[i]),
            ],
          ],
        );
        final scaler = MediaQuery.textScalerOf(context);
        // Android's wider-phone type scale made this box much taller than the
        // pill, leaving an empty band under each row. Size it to the pill.
        final ios = PhoneTextScale.iosStandard * PhoneFontSize.instance.step;
        final hug = 21 + scaler.scale(13) * 1.5;
        final viewH = scaler.scale(1) > ios + 0.02 ? hug : scaler.scale(56);
        double offset = 0;
        double max = 0;
        if (scroll && _scroll.hasClients) {
          offset = _scroll.offset;
          max = _scroll.position.maxScrollExtent;
        }
        final atEnd = _scroll.hasClients && offset >= max - 2;
        final showLeft = scroll && offset > 2;
        final showRight = scroll && !atEnd;
        final fraction = max <= 0 ? 0.0 : (offset / max).clamp(0.0, 1.0);
        final viewportFrac = (width / contentW).clamp(0.2, 1.0);

        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(count, scroll),
              const SizedBox(height: 4),
              SizedBox(
                height: viewH,
                child: Stack(
                  children: [
                    if (scroll)
                      SingleChildScrollView(
                        controller: _scroll,
                        scrollDirection: Axis.horizontal,
                        child: row,
                      )
                    else
                      row,
                    if (showLeft) const _EdgeFade(left: true),
                    if (showRight) const _EdgeFade(left: false),
                  ],
                ),
              ),
              if (scroll) ...[
                const SizedBox(height: 6),
                _track(fraction, viewportFrac),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _header(int count, bool scroll) {
    final titleStyle = TextStyle(
      color: CookTheme.muted,
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.8,
    );
    return Row(
      children: [
        Expanded(
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: TextStyle(
            color: CookTheme.muted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (scroll)
          Icon(
            Icons.chevron_right,
            size: 16,
            color: CookTheme.muted,
          ),
      ],
    );
  }

  Widget _track(double fraction, double viewportFrac) {
    return Center(
      child: SizedBox(
        width: 48,
        height: 3,
        child: LayoutBuilder(
          builder: (context, c) {
            final track = c.maxWidth;
            final thumbW = (viewportFrac * track).clamp(10.0, track);
            final left = fraction * (track - thumbW);
            return Stack(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: CookTheme.muted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: const SizedBox.expand(),
                ),
                Positioned(
                  left: left,
                  width: thumbW,
                  top: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: CookTheme.fg.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _EdgeFade extends StatelessWidget {
  const _EdgeFade({required this.left});

  final bool left;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      width: 18,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: left ? Alignment.centerRight : Alignment.centerLeft,
              colors: [
                CookTheme.bgTop,
                CookTheme.bgTop.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
