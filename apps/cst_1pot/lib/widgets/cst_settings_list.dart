import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';

import '../more_ui.dart';
import 'gx_path_bar.dart';

export 'gx_path_bar.dart';

/// GX Settings page: path bar + body. Tap an earlier crumb to pop to that page.
class GxSettingsScaffold extends StatelessWidget {
  const GxSettingsScaffold({
    super.key,
    required this.path,
    required this.body,
    this.onRootBack,
  });

  /// First entry is the navigator root. Last is the current page.
  final List<String> path;
  final Widget body;

  /// When the nested navigator cannot pop (hub root), leave this tab.
  final VoidCallback? onRootBack;

  /// Settings stays the first crumb unless this bar is a recipe path.
  static List<String> withSettingsRoot(List<String> path) {
    if (path.isEmpty) return const ['Settings'];
    if (path.first == 'Settings' || path.first == 'Recipes') return path;
    return ['Settings', ...path];
  }

  /// Chips shown in [GxPathBar]. Omits leading Settings (Settings tab is enough).
  static List<String> pathForBar(List<String> fullPath) {
    final full = withSettingsRoot(fullPath);
    if (full.isEmpty) return const [];
    if (full.first == 'Settings') {
      if (full.length <= 1) return const [];
      return full.sublist(1);
    }
    return full;
  }

  /// Maps a tap on [pathForBar] to an index in [withSettingsRoot].
  static int barIndexToFullIndex(List<String> fullPath, int barIndex) {
    final full = withSettingsRoot(fullPath);
    if (full.isNotEmpty && full.first == 'Settings' && full.length > 1) {
      return barIndex + 1;
    }
    return barIndex;
  }

  /// Pop until [path] index [index] is the top page.
  static void popToCrumb(BuildContext context, List<String> path, int index) {
    final full = withSettingsRoot(path);
    final pops = full.length - 1 - index;
    final nav = Navigator.of(context);
    for (var i = 0; i < pops; i++) {
      if (!nav.canPop()) break;
      nav.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop() || onRootBack != null;
    void back() {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).maybePop();
        return;
      }
      onRootBack?.call();
    }

    final full = withSettingsRoot(path);
    final barPath = pathForBar(path);
    return Scaffold(
      backgroundColor: MoreUi.bg,
      body: SafeArea(
        top: true,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GxPathBar(
              path: barPath,
              canPop: canPop,
              onBack: back,
              onCrumb: (barIndex) => popToCrumb(
                context,
                full,
                barIndexToFullIndex(full, barIndex),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// iOS 26+ back button: chevron in a round glass-style button.
class CstBackCircle extends StatelessWidget {
  const CstBackCircle({super.key, this.onTap, this.semanticLabel = 'Back'});

  final VoidCallback? onTap;
  final String semanticLabel;

  static Widget glyph() => Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: MoreUi.card,
          shape: BoxShape.circle,
          border: Border.all(color: MoreUi.border.withValues(alpha: 0.55), width: 0.8),
        ),
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.only(right: 2),
          child: Icon(Icons.arrow_back_ios_new, color: MoreUi.text, size: 18),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(width: 44, height: 44, child: Center(child: glyph())),
      ),
    );
  }
}

/// iOS-style 44 pt navigation bar: "‹ Back" in system blue, centered title.
class CstNavBar extends StatelessWidget implements PreferredSizeWidget {
  const CstNavBar({
    super.key,
    required this.title,
    this.backLabel,
    this.onBack,
    this.actions = const <Widget>[],
  });

  final String title;

  /// Null hides the back button.
  final String? backLabel;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(44);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 110),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: MoreUi.text,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.4,
                ),
              ),
            ),
          ),
          if (backLabel != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: CstBackCircle(onTap: onBack, semanticLabel: backLabel!),
              ),
            ),
          if (actions.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
        ],
      ),
    );
  }
}

/// Compact GX switch (not Home Go/Door 76x38).
class GxSwitch extends StatelessWidget {
  const GxSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  static const double width = 51;
  static const double height = 31;
  static const double inset = 2;

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: CupertinoSwitch(
        value: value,
        activeTrackColor: MoreUi.green,
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}

class GxRadio extends StatelessWidget {
  const GxRadio({super.key, required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    const size = 22.0;
    if (!selected) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: MoreUi.tertiary, width: 2),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: MoreUi.crumbBlue,
        shape: BoxShape.circle,
      ),
    );
  }
}

class GxConfirmButton extends StatelessWidget {
  const GxConfirmButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Material(
        color: MoreUi.crumb,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                color: MoreUi.blue,
                fontSize: 17,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// GX inset card with optional section header / footer.
class CstSettingsSection extends StatelessWidget {
  const CstSettingsSection({
    super.key,
    this.header,
    this.footer,
    required this.children,
    this.fill = false,
  });

  final String? header;
  final String? footer;
  final List<Widget> children;

  /// Stretch each row so the section uses the height it is given.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: MoreUi.card,
        borderRadius: BorderRadius.circular(MoreUi.groupRadius),
        boxShadow: MoreUi.cardShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(MoreUi.groupRadius),
        child: Column(
          children: [
            for (final child in children)
              if (fill) Expanded(child: child) else child,
          ],
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: fill ? 0 : MoreUi.groupGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null && header!.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, MoreUi.headerBelow),
              child: Text(header!, style: MoreUi.sectionStyle),
            ),
          ],
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: MoreUi.card,
                borderRadius: BorderRadius.circular(MoreUi.groupRadius),
                boxShadow: MoreUi.cardShadow,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(MoreUi.groupRadius),
                child: children[i],
              ),
            ),
          ],
          if (footer != null && footer!.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, MoreUi.footerAbove, 16, 0),
              child: Text(footer!, style: MoreUi.captionStyle),
            ),
          ],
        ],
      ),
    );
  }
}

/// Standalone GX choice card (title + description + radio).
class GxChoiceCard extends StatelessWidget {
  const GxChoiceCard({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: MoreUi.card,
        borderRadius: BorderRadius.circular(MoreUi.groupRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(MoreUi.groupRadius),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(MoreUi.groupRadius),
              boxShadow: MoreUi.cardShadow,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: MoreUi.tileTitleStyle.copyWith(
                          color: MoreUi.text,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(subtitle!, style: MoreUi.tileSubtitleStyle),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                GxRadio(selected: selected),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rows that belong to one setting and share a single card.
class CstSettingsCluster extends StatelessWidget {
  const CstSettingsCluster({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

/// One row inside [CstSettingsSection].
class CstSettingsRow extends StatelessWidget {
  const CstSettingsRow({
    super.key,
    required this.title,
    this.value,
    this.valueColor,
    this.subtitle,
    this.leading,
    this.leadingChild,
    this.trailing,
    this.showChevron = false,
    this.selected = false,
    this.radio = false,
    this.switchValue,
    this.onSwitchChanged,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
    this.showTopDivider = false,
    this.dividerAfterLeading = true,
    this.connected = false,
    this.valueOnNewLine = false,
    this.fill = false,
  });

  final String title;
  final String? value;
  /// Long values (e.g. mDNS hostname) under the title, full width, wrapped.
  final bool valueOnNewLine;
  final Color? valueColor;
  final String? subtitle;
  final IconData? leading;
  final Widget? leadingChild;
  final Widget? trailing;
  final bool showChevron;
  final bool selected;
  final bool radio;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitchChanged;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;
  final bool showTopDivider;
  final bool dividerAfterLeading;
  final bool connected;

  /// Grow to the height of an [Expanded] parent.
  final bool fill;

  void _handleTap() {
    if (!enabled) return;
    if (onTap != null) {
      onTap!();
      return;
    }
    if (switchValue != null && onSwitchChanged != null) {
      onSwitchChanged!(!switchValue!);
    }
  }

  @override
  Widget build(BuildContext context) {
    // iOS: a tappable row that just performs an action (no chevron, value,
    // switch or selection) uses tinted text.
    final isAction = onTap != null &&
        !showChevron &&
        switchValue == null &&
        !radio &&
        !selected &&
        trailing == null &&
        (value == null || value!.isEmpty) &&
        !connected;
    final titleColor = !enabled
        ? MoreUi.muted
        : isAction
            ? MoreUi.blue
            : MoreUi.text;
    final mute = enabled ? MoreUi.muted : MoreUi.muted.withValues(alpha: 0.55);

    Widget? trail = trailing;
    if (switchValue != null) {
      trail = GxSwitch(
        value: switchValue!,
        enabled: enabled,
        onChanged: enabled ? onSwitchChanged : null,
      );
    } else if (radio || selected) {
      trail = GxRadio(selected: selected);
    } else if (showChevron) {
      trail = Icon(Icons.arrow_forward_ios, color: MoreUi.tertiary, size: 14);
    }

    if (value != null && value!.isNotEmpty && !valueOnNewLine) {
      final valueText = Text(
        value!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.right,
        style: TextStyle(
          color: valueColor ?? mute,
          fontSize: MoreUi.value,
          letterSpacing: -0.4,
        ),
      );
      if (trail != null) {
        trail = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: valueText,
            ),
            const SizedBox(width: 6),
            trail,
          ],
        );
      } else {
        trail = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 170),
          child: valueText,
        );
      }
    }

    // Each row is its own card. The flag stays so existing call sites compile.
    showTopDivider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled && (onTap != null || onSwitchChanged != null)
                ? _handleTap
                : null,
            onLongPress: enabled ? onLongPress : null,
            splashColor: MoreUi.press,
            highlightColor: MoreUi.press,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: MoreUi.rowMinHeight),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: subtitle != null && subtitle!.isNotEmpty ? 8 : 6,
                ),
                child: Row(
                  children: [
                    if (connected) ...[
                      Icon(Icons.check, color: MoreUi.blue, size: 18),
                      const SizedBox(width: 10),
                    ] else if (leadingChild != null) ...[
                      leadingChild!,
                      const SizedBox(width: 12),
                    ] else if (leading != null) ...[
                      Icon(leading, color: MoreUi.blue, size: 22),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            style: MoreUi.tileTitleStyle.copyWith(
                              color: titleColor,
                            ),
                          ),
                          if (subtitle != null && subtitle!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                subtitle!,
                                style: MoreUi.tileSubtitleStyle.copyWith(
                                  color: mute,
                                  height: 1.25,
                                ),
                              ),
                            ),
                          if (valueOnNewLine &&
                              value != null &&
                              value!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: SelectableText(
                                value!,
                                style: TextStyle(
                                  color: valueColor ?? MoreUi.text,
                                  fontSize: MoreUi.value,
                                  letterSpacing: -0.2,
                                  height: 1.25,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (trail != null && !valueOnNewLine) ...[
                      const SizedBox(width: 8),
                      trail,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
