import 'dart:convert';

import 'ha_frontend_bridge.dart';
import 'ha_hass_token_store_io.dart'
    if (dart.library.html) 'ha_hass_token_store_web.dart' as hass_store;

class HaAuthTokens {
  HaAuthTokens({
    required this.accessToken,
    this.refreshToken,
    this.parentAuth,
  });

  final String accessToken;
  final String? refreshToken;
  final HaParentAuthSnapshot? parentAuth;

  static HaAuthTokens? fromBrowserStorage() {
    final raw = hass_store.readHassTokensRaw();
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final access = map['access_token']?.toString() ?? '';
      if (access.isEmpty) return null;
      return HaAuthTokens(
        accessToken: access,
        refreshToken: map['refresh_token']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }

  /// POST /auth/token (same-origin). Returns a new access token or null.
  static Future<String?> refreshAccessToken(String refreshToken) {
    return hass_store.refreshHassAccessToken(refreshToken);
  }
}
