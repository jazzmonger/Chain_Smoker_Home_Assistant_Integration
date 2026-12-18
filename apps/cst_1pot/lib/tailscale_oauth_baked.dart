/// Ship-time Tailscale OAuth client ID (PKCE; safe to embed in the app binary).
///
/// Register once at Tailscale: device provisioning app, redirect
/// `com.chainsmoker.cst1pot://tailscale-oauth`, scope `auth_keys:create:once`.
///
/// Copy [tailscale_oauth_baked.example.dart] to this file and set [clientId],
/// or pass `--dart-define=CST_TAILSCALE_OAUTH_CLIENT_ID=tskey-client-...` at build.
abstract final class TailscaleOAuthBaked {
  static const clientId = '';
}
