import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_setup_store.dart';
import 'push_notify.dart';

/// Which cook alerts this phone posts as system notifications.
/// Both are on until the user turns one off in Settings.
class NotificationChoices extends ChangeNotifier {
  NotificationChoices._();

  static final instance = NotificationChoices._();

  var allowed = true;
  var recipe = true;
  var fireOut = true;
  var temperature = true;
  var pellet = true;

  bool allows(String kind) {
    if (!allowed) return false;
    switch (kind) {
      case 'recipe':
        return recipe;
      case 'fire_out':
        return fireOut;
      case 'temp':
        return temperature;
      case 'pellet':
        return pellet;
      default:
        return true;
    }
  }

  String summary({bool fireOutAvailable = true, bool pelletAvailable = true}) {
    if (!allowed) return 'Off';
    final parts = <String>[
      if (recipe) 'Recipe',
      if (fireOut && fireOutAvailable) 'Fire',
      if (temperature) 'Temp',
      if (pellet && pelletAvailable) 'Pellet',
    ];
    if (parts.isEmpty) return 'Off';
    return parts.join(', ');
  }

  Future<void> load() async {
    allowed = await AppSetupStore.loadNotifyAllowed();
    recipe = await AppSetupStore.loadNotifyRecipe();
    fireOut = await AppSetupStore.loadNotifyFireOut();
    temperature = await AppSetupStore.loadNotifyTemp();
    pellet = await AppSetupStore.loadNotifyPellet();
    notifyListeners();
  }

  Future<void> setAllowed(bool on) async {
    allowed = on;
    await AppSetupStore.saveNotifyAllowed(on);
    notifyListeners();
    unawaited(PushNotify.instance.syncSwitches());
  }

  Future<void> setRecipe(bool on) async {
    recipe = on;
    await AppSetupStore.saveNotifyRecipe(on);
    notifyListeners();
    unawaited(PushNotify.instance.syncSwitches());
  }

  Future<void> setFireOut(bool on) async {
    fireOut = on;
    await AppSetupStore.saveNotifyFireOut(on);
    notifyListeners();
    unawaited(PushNotify.instance.syncSwitches());
  }

  Future<void> setTemperature(bool on) async {
    temperature = on;
    await AppSetupStore.saveNotifyTemp(on);
    notifyListeners();
    unawaited(PushNotify.instance.syncSwitches());
  }

  Future<void> setPellet(bool on) async {
    pellet = on;
    await AppSetupStore.saveNotifyPellet(on);
    notifyListeners();
    unawaited(PushNotify.instance.syncSwitches());
  }
}
