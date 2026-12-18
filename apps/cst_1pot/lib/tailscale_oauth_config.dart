import 'tailscale_oauth_baked.dart';

/// Chain Smoker Tailscale device-provisioning OAuth (PKCE, phone-only exchange).
abstract final class TailscaleOAuthConfig {
  static const redirectUri = 'com.chainsmoker.cst1pot://tailscale-oauth';

  /// Build-time override: --dart-define=CST_TAILSCALE_OAUTH_CLIENT_ID=...
  static const _clientIdFromEnvironment = String.fromEnvironment(
    'CST_TAILSCALE_OAUTH_CLIENT_ID',
    defaultValue: '',
  );

  /// Environment, then [TailscaleOAuthBaked.clientId] in `tailscale_oauth_baked.dart`.
  static String get effectiveClientId {
    if (_clientIdFromEnvironment.isNotEmpty) {
      return _clientIdFromEnvironment;
    }
    return TailscaleOAuthBaked.clientId;
  }

  static const tailscaleStartUrl = 'https://login.tailscale.com/start';

  static const authorizeBase =
      'https://login.tailscale.com/a/oauth_authorize';

  static const tokenUrl = 'https://api.tailscale.com/api/v2/oauth/token';

  static const adminAuthKeysUrl =
      'https://login.tailscale.com/admin/settings/keys';
}
