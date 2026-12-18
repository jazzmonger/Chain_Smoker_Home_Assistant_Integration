import 'package:flutter/foundation.dart';

import 'app_setup_store.dart';

class HomeAssistantState {
  const HomeAssistantState({
    this.configured = false,
    this.baseUrl = '',
  });

  final bool configured;
  final String baseUrl;

  static const empty = HomeAssistantState();
}

/// Phone-side HA address book only. Reachability and API session are on the controller.
class HomeAssistantLink {
  final ValueNotifier<HomeAssistantState> state = ValueNotifier(
    HomeAssistantState.empty,
  );

  Future<void> refreshFromStore() async {
    final base = await AppSetupStore.loadHomeAssistantBaseUrl();
    if (base == null || base.isEmpty) {
      state.value = HomeAssistantState.empty;
      return;
    }
    state.value = HomeAssistantState(configured: true, baseUrl: base);
  }

  Future<void> saveBaseUrl(String raw) async {
    await AppSetupStore.saveHomeAssistantBaseUrl(raw);
    await refreshFromStore();
  }

  Future<void> clear() async {
    await AppSetupStore.clearHomeAssistantBaseUrl();
    state.value = HomeAssistantState.empty;
  }

  void dispose() {
    state.dispose();
  }
}
