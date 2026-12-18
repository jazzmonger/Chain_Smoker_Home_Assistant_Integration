import 'app_setup_store.dart';
import 'controller_registry.dart';
import 'lan_host.dart';

/// Portal `smoker_alias` for one controller hostname, not the active-slot global name.
abstract final class PortalSmokerAlias {
  static Future<String?> forLanHostname(String hostname) async {
    final host = hostname.trim();
    if (host.isEmpty) return null;
    await ControllerRegistry.instance.ensureLoaded();
    for (final p in ControllerRegistry.instance.profiles) {
      final matches = LanHost.deviceIdsMatch(p.deviceId, host) ||
          (p.lanHost != null && LanHost.deviceIdsMatch(p.lanHost, host));
      if (!matches) continue;
      final n = p.displayName?.trim();
      if (n != null && n.isNotEmpty && !LanHost.isHardwareIdLabel(n, p.deviceId)) {
        return n;
      }
    }
    final active = ControllerRegistry.instance.activeDeviceId;
    if (active != null && LanHost.deviceIdsMatch(active, host)) {
      return AppSetupStore.loadSmokerDisplayName();
    }
    return null;
  }

  static Future<String> forPortalBind(String hostname) async {
    // Setup saves the typed name and this hostname together just before the
    // account step. The registry still points at the previous controller (or
    // holds this one's old name), so the typed name wins here.
    final setupHost = (await AppSetupStore.loadHost())?.trim() ?? '';
    if (setupHost.isNotEmpty && LanHost.deviceIdsMatch(setupHost, hostname)) {
      final typed = (await AppSetupStore.loadSmokerDisplayName())?.trim();
      if (typed != null && typed.isNotEmpty) return typed;
    }
    final scoped = await forLanHostname(hostname);
    if (scoped != null && scoped.trim().isNotEmpty) return scoped.trim();
    await ControllerRegistry.instance.ensureLoaded();
    final active = ControllerRegistry.instance.activeDeviceId;
    if (active != null && LanHost.deviceIdsMatch(active, hostname)) {
      final global = (await AppSetupStore.loadSmokerDisplayName())?.trim();
      if (global != null && global.isNotEmpty) return global;
    }
    return 'Chain Smoker';
  }
}