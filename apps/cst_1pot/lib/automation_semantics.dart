/// Accessibility labels for Appium / XCUITest / integration tests.
abstract final class AutomationSemantics {
  static const connecting = 'cst_connecting';
  static const smokerConnected = 'cst_smoker_connected';
  static const smokerDisconnected = 'cst_smoker_disconnected';
  static const setpointPlus = 'cst_setpoint_plus';
  static const setpointMinus = 'cst_setpoint_minus';
  static const modeOff = 'cst_mode_off';
  static const modeHeat = 'cst_mode_heat';
  static const modeSmoke = 'cst_mode_smoke';
  static const fan = 'cst_fan';
  static const auger = 'cst_auger';
  static const ign = 'cst_ign';

  /// First-run onboarding (integration_test / Appium).
  static const onboardingScan = 'cst_onboarding_scan';
  static const onboardingBlePick = 'cst_onboarding_ble_pick';
  static const onboardingNameContinue = 'cst_onboarding_name_continue';
  static const onboardingCellPhoneContinue = 'cst_onboarding_cell_phone_continue';
  static const onboardingPortalSubmit = 'cst_onboarding_portal_submit';
  static const onboardingPortalSignIn = 'cst_onboarding_portal_signin';
  static const onboardingPortalReset = 'cst_onboarding_portal_reset';
  static const onboardingSuccessContinue = 'cst_onboarding_success_continue';
  static const onboardingWifiSend = 'cst_onboarding_wifi_send';
}
