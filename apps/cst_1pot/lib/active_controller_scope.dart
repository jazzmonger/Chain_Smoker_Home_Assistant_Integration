import 'package:flutter/widgets.dart';

import 'controller_profile.dart';
import 'controller_registry.dart';

/// Notifies subtree when the active controller changes.
class ActiveControllerScope extends InheritedNotifier<ControllerRegistry> {
  const ActiveControllerScope({
    required ControllerRegistry registry,
    required super.child,
    super.key,
  }) : super(notifier: registry);

  static ControllerRegistry of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<ActiveControllerScope>();
    assert(scope != null, 'ActiveControllerScope not found');
    final registry = scope?.notifier;
    if (registry != null) return registry;
    return ControllerRegistry.instance;
  }

  static ControllerProfile? activeProfileOf(BuildContext context) {
    return of(context).activeProfile;
  }
}
