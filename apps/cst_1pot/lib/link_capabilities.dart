/// Transport capability flags — phone, HA embed, and portal web share one shell.
class LinkCapabilities {
  const LinkCapabilities({
    required this.embedded,
    required this.ble,
    required this.localNotify,
    required this.wifiProvision,
    required this.portalRecipes,
    required this.haRecipes,
    required this.tuningTab,
    required this.compactSettingsHub,
    required this.vpsTempsBackfill,
    required this.firmwareBanners,
    required this.lanStatusChrome,
    required this.controllerPicker,
    required this.recipeAutoFollow,
  });

  /// Home Assistant iframe / same-origin embed (not the phone app).
  final bool embedded;

  final bool ble;
  final bool localNotify;
  final bool wifiProvision;
  final bool portalRecipes;
  final bool haRecipes;
  final bool tuningTab;
  final bool compactSettingsHub;
  final bool vpsTempsBackfill;
  final bool firmwareBanners;
  final bool lanStatusChrome;
  final bool controllerPicker;

  /// Open the running recipe when the user selects the Recipes tab.
  /// It does not switch tabs on its own. Phone and HA embed both do this.
  final bool recipeAutoFollow;

  /// Integration probes (portal All Temps): the phone calls the portal, the HA
  /// panel reads it through Home Assistant.
  bool get probeFeed => vpsTempsBackfill || embedded;

  static const phone = LinkCapabilities(
    embedded: false,
    ble: true,
    localNotify: true,
    wifiProvision: true,
    portalRecipes: true,
    haRecipes: false,
    tuningTab: false,
    compactSettingsHub: false,
    vpsTempsBackfill: true,
    firmwareBanners: true,
    lanStatusChrome: true,
    controllerPicker: true,
    recipeAutoFollow: true,
  );

  static const haEmbed = LinkCapabilities(
    embedded: true,
    ble: false,
    localNotify: false,
    wifiProvision: false,
    portalRecipes: false,
    haRecipes: true,
    tuningTab: true,
    compactSettingsHub: true,
    vpsTempsBackfill: false,
    firmwareBanners: false,
    lanStatusChrome: false,
    controllerPicker: false,
    recipeAutoFollow: true,
  );

  static const portalWeb = LinkCapabilities(
    embedded: false,
    ble: false,
    localNotify: false,
    wifiProvision: false,
    portalRecipes: false,
    haRecipes: false,
    tuningTab: false,
    compactSettingsHub: false,
    vpsTempsBackfill: false,
    firmwareBanners: false,
    lanStatusChrome: false,
    controllerPicker: false,
    recipeAutoFollow: false,
  );
}