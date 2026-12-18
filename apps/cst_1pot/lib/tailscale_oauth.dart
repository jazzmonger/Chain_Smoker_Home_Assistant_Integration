import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

import 'tailscale_oauth_config.dart';
import 'tailscale_remote_provision.dart';

class TailscaleOAuthException implements Exception {
  TailscaleOAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// PKCE-only Tailscale login; returns a one-time tskey-auth-… for one device.
abstract final class TailscaleOAuth {
  static String _base64UrlNoPad(List<int> bytes) {
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static String _randomVerifier() {
    final rand = Random.secure();
    final bytes = List<int>.generate(48, (_) => rand.nextInt(256));
    return _base64UrlNoPad(bytes);
  }

  static String _challengeFor(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return _base64UrlNoPad(digest.bytes);
  }

  static String _randomState() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    return _base64UrlNoPad(bytes);
  }

  static bool get isConfigured => TailscaleOAuthConfig.effectiveClientId.isNotEmpty;

  /// Opens the system browser / ASWebAuth session. No CST server hop.
  static Future<String> fetchOneTimeAuthKey() async {
    if (!isConfigured) {
      throw TailscaleOAuthException(
        'Tailscale OAuth is not configured in this build. '
        'Paste an auth key from login.tailscale.com/admin/settings/keys.',
      );
    }
    if (kIsWeb) {
      throw TailscaleOAuthException('Tailscale OAuth requires the iOS app.');
    }

    final verifier = _randomVerifier();
    final challenge = _challengeFor(verifier);
    final state = _randomState();
    final clientId = TailscaleOAuthConfig.effectiveClientId;
    final redirect = TailscaleOAuthConfig.redirectUri;

    final authorize = Uri.parse(TailscaleOAuthConfig.authorizeBase).replace(
      queryParameters: {
        'client_id': clientId,
        'redirect_uri': redirect,
        'scope': 'auth_keys:create:once',
        'state': state,
        'response_type': 'code',
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      },
    );

    String callback;
    try {
      callback = await FlutterWebAuth2.authenticate(
        url: authorize.toString(),
        callbackUrlScheme: 'com.chainsmoker.cst1pot',
      );
    } on Exception catch (e) {
      throw TailscaleOAuthException('Sign-in cancelled or failed ($e).');
    }

    final cb = Uri.parse(callback);
    if (cb.queryParameters['state'] != state) {
      throw TailscaleOAuthException('Tailscale sign-in state mismatch.');
    }
    final err = cb.queryParameters['error'];
    if (err != null && err.isNotEmpty) {
      final desc = cb.queryParameters['error_description'] ?? err;
      throw TailscaleOAuthException(desc);
    }
    final code = cb.queryParameters['code']?.trim() ?? '';
    if (code.isEmpty) {
      throw TailscaleOAuthException('Tailscale did not return an authorization code.');
    }

    final tokenRes = await http.post(
      Uri.parse(TailscaleOAuthConfig.tokenUrl),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirect,
        'client_id': clientId,
        'code_verifier': verifier,
      },
    );

    if (tokenRes.statusCode < 200 || tokenRes.statusCode >= 300) {
      throw TailscaleOAuthException(
        'Tailscale token exchange failed (${tokenRes.statusCode}). '
        'PKCE may not be enabled for this OAuth app; use manual auth key paste.',
      );
    }

    Map<String, dynamic> body;
    try {
      body = jsonDecode(tokenRes.body) as Map<String, dynamic>;
    } catch (_) {
      throw TailscaleOAuthException('Tailscale returned an invalid token response.');
    }

    final key = (body['access_token'] ?? body['accessToken'] ?? '')
        .toString()
        .trim();
    final hint = TailscaleRemoteProvision.phoneEnrollKeyHint(key);
    if (hint != null) {
      throw TailscaleOAuthException(hint);
    }
    return key;
  }
}
