import 'package:flutter/material.dart';

import 'onboarding_theme.dart';

/// Six hex controller id for pairing screens (from [OnboardingUnitMacScope]).
class OnboardingUnitMacScope extends InheritedWidget {
  const OnboardingUnitMacScope({
    super.key,
    required this.mac6,
    required super.child,
  });

  final String? mac6;

  static String? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<OnboardingUnitMacScope>();
    final raw = scope?.mac6?.trim() ?? '';
    return raw.isEmpty ? null : raw;
  }

  @override
  bool updateShouldNotify(OnboardingUnitMacScope oldWidget) {
    return oldWidget.mac6 != mac6;
  }
}

/// Centered unit id shown at the top of pairing and onboarding screens.
class OnboardingUnitMacBar extends StatelessWidget {
  const OnboardingUnitMacBar({super.key, this.mac6});

  final String? mac6;

  @override
  Widget build(BuildContext context) {
    final label = (mac6 ?? OnboardingUnitMacScope.maybeOf(context))?.trim() ?? '';
    if (label.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: OnboardingTheme.muted,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: 2,
        ),
      ),
    );
  }
}

/// Full-screen onboarding push with no system/material back chevron.
Route<T> onboardingPageRoute<T>(Widget page, {String? unitMac6}) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondaryAnimation) {
      final base = Theme.of(context);
      final mac = unitMac6 ?? OnboardingUnitMacScope.maybeOf(context);
      return OnboardingUnitMacScope(
        mac6: mac,
        child: Theme(
          data: base.copyWith(
            actionIconTheme: ActionIconThemeData(
              backButtonIconBuilder: (_) => const SizedBox.shrink(),
            ),
          ),
          child: page,
        ),
      );
    },
    transitionsBuilder: (context, animation, secondaryAnimation, child) => child,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
  );
}

class OnboardingScaffold extends StatelessWidget {
  const OnboardingScaffold({
    super.key,
    this.title,
    this.subtitle,
    this.subtitleStyle,
    required this.body,
    this.bottom,
    this.leading,
    this.trailing,
    this.resizeForKeyboard = false,
    this.unitMac6,
  });

  final String? title;
  final String? subtitle;
  final TextStyle? subtitleStyle;
  final bool resizeForKeyboard;
  final Widget body;
  final Widget? bottom;
  final Widget? leading;
  final Widget? trailing;
  final String? unitMac6;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OnboardingTheme.bg,
      resizeToAvoidBottomInset: resizeForKeyboard,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OnboardingUnitMacBar(mac6: unitMac6),
            if (leading != null || trailing != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Row(
                  children: [
                    if (leading != null) leading!,
                    const Spacer(),
                    if (trailing != null) trailing!,
                  ],
                ),
              ),
            if (title != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(title!, textAlign: TextAlign.center, style: OnboardingTheme.titleStyle),
              ),
            ],
            if (subtitle != null) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: subtitleStyle ?? OnboardingTheme.subtitleStyle,
                ),
              ),
            ],
            Expanded(child: body),
            if (bottom != null) bottom!,
          ],
        ),
      ),
    );
  }
}

class OnboardingPillButton extends StatelessWidget {
  const OnboardingPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.accent = false,
    this.enabled = true,
    this.compact = false,
    this.semanticsLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool accent;
  final bool enabled;
  final bool compact;
  /// When set, exposed to integration_test / Appium instead of the visible label.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final bg = accent ? OnboardingTheme.accent : OnboardingTheme.pillButton;
    final pill = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: enabled ? bg : OnboardingTheme.pillButton.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: double.infinity,
            height: compact ? 44 : 52,
            child: Center(
              child: Text(
                label,
                style: (compact ? OnboardingTheme.linkStyle.copyWith(fontSize: 15) : OnboardingTheme.linkStyle).copyWith(
                  color: OnboardingTheme.text,
                  fontWeight: FontWeight.w500,
                  decoration: accent ? TextDecoration.none : TextDecoration.underline,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final labelForA11y = semanticsLabel;
    if (labelForA11y == null || labelForA11y.isEmpty) return pill;
    return Semantics(
      button: true,
      label: labelForA11y,
      enabled: enabled,
      child: ExcludeSemantics(child: pill),
    );
  }
}

class OnboardingSuggestionChip extends StatelessWidget {
  const OnboardingSuggestionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? OnboardingTheme.accent.withValues(alpha: 0.35) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? OnboardingTheme.accent : OnboardingTheme.text,
              width: selected ? 2 : 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: OnboardingTheme.text,
              fontSize: 15,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class OnboardingNetworkList extends StatelessWidget {
  const OnboardingNetworkList({
    super.key,
    required this.items,
    required this.onTap,
    this.selected,
  });

  final List<String> items;
  final String? selected;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: OnboardingTheme.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: OnboardingTheme.cardBorder),
            ListTile(
              leading: const Icon(Icons.wifi, color: OnboardingTheme.text, size: 22),
              title: Text(
                items[i],
                style: const TextStyle(color: OnboardingTheme.text, fontSize: 16),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, color: OnboardingTheme.muted, size: 18),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right,
                    color: OnboardingTheme.muted,
                    size: 22,
                  ),
                ],
              ),
              onTap: () => onTap(items[i]),
            ),
          ],
        ],
      ),
    );
  }
}
