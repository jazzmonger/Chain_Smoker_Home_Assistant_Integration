import 'dart:convert';
import 'dart:html' as html;

String? readHassTokensRaw() {
  try {
    return html.window.localStorage['hassTokens'];
  } catch (_) {
    return null;
  }
}

/// POST /auth/token and store the new tokens. Returns the access token.
Future<String?> refreshHassAccessToken(String refreshToken) async {
  try {
    final resp = await html.HttpRequest.request(
      '/auth/token',
      method: 'POST',
      sendData:
          'grant_type=refresh_token&refresh_token=${Uri.encodeComponent(refreshToken)}',
      requestHeaders: const {
        'Content-Type': 'application/x-www-form-urlencoded',
      },
    );
    if (resp.status != 200) return null;
    final map = jsonDecode(resp.responseText ?? '') as Map<String, dynamic>;
    final access = map['access_token']?.toString();
    if (access == null || access.isEmpty) return null;
    html.window.localStorage['hassTokens'] = jsonEncode({
      'access_token': access,
      'refresh_token': map['refresh_token']?.toString() ?? refreshToken,
      'expires_in': map['expires_in'],
    });
    return access;
  } catch (_) {
    return null;
  }
}
