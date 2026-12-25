import 'dart:async';
import 'dart:convert';

import 'package:cst_1pot/lan_host.dart';
import 'package:cst_1pot/link_trace.dart';
import 'package:cst_1pot/secure_prefs.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// Home Assistant panel only: recipe calls go through HA, which holds the
/// portal session (the iframe has none).
abstract class PortalHaBridge {
  Future<PortalRecipeWriteResult> saveRecipe(
    String? id,
    String name,
    List<Map<String, dynamic>> steps,
  );
  Future<PortalRecipeWriteResult> duplicateRecipe(String id);
  Future<String?> deleteRecipe(String id);
  Future<PortalRecipeList> fetchRecipes();

  /// Account the integration is signed in as, or null when signed out.
  Future<String?> signedInAs();
}

/// True when a delete error only means the recipe is already gone from the
/// account, so the list should drop the row instead of showing a failure.
bool portalRecipeAlreadyGone(String? error) {
  if (error == null) return false;
  return error.toLowerCase().contains('not found');
}

/// Consumer portal JSON API (VPS instance, no fleet admin).
class PortalApi {
  /// Set by the HA panel link. Null on the phone and the portal web app.
  static PortalHaBridge? haBridge;

  static const defaultBase = 'https://1pot.chainsmoker.net/1pot';
  static const requestTimeout = Duration(seconds: 25);
  static const renamePollTimeout = Duration(seconds: 8);

  /// Portal Live page: the browser session cookie is the login. No bearer.
  static bool browserCookieSession = false;

  PortalApi({String? baseUrl})
      : baseUrl = baseUrl ??
            (browserCookieSession ? browserPortalBase() : defaultBase);

  final String baseUrl;

  /// Same origin as `/1pot/live/`, so the session cookie is sent.
  static String browserPortalBase() {
    if (!kIsWeb) return defaultBase;
    final base = Uri.base;
    final path = base.path;
    final idx = path.indexOf('/live/');
    final mount = idx > 0 ? path.substring(0, idx) : '/1pot';
    if (base.hasScheme && base.host.isNotEmpty) {
      return '${base.scheme}://${base.authority}$mount';
    }
    return defaultBase;
  }

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  Future<http.Response> _post(
    Uri uri, {
    required String body,
    Map<String, String>? headers,
  }) {
    final h = <String, String>{'Content-Type': 'application/json', ...?headers};
    return http.post(uri, headers: h, body: body).timeout(requestTimeout);
  }

  Future<http.Response> _patch(Uri uri, {required String body, Map<String, String>? headers}) {
    final h = <String, String>{'Content-Type': 'application/json', ...?headers};
    return http.patch(uri, headers: h, body: body).timeout(requestTimeout);
  }

  Future<http.Response> _get(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = requestTimeout,
  }) {
    return http
        .get(uri, headers: headers)
        .timeout(timeout);
  }

  Future<Map<String, String>> _authHeaders() async {
    final session = await SecurePrefs.readPortalSession();
    if (session != null && session.isNotEmpty) {
      return {'Authorization': 'Bearer $session'};
    }
    if (browserCookieSession) {
      return const {'X-Requested-With': 'cst-portal'};
    }
    return {};
  }

  /// Save [portal_session] from register/login JSON when present.
  static Future<void> persistSessionFromResponse(
    Map<String, dynamic> body,
  ) async {
    final token = body['portal_session']?.toString().trim() ?? '';
    if (token.isNotEmpty) {
      await SecurePrefs.writePortalSession(token);
      LinkTrace.instance.cloud('Online portal sign-in session saved');
    }
  }

  /// Controllers on the signed-in portal account.
  Future<List<PortalMyDevice>> fetchMyDevices({
    Duration timeout = requestTimeout,
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return [];
    final res = await _get(_u('/api/my-devices'), headers: headers, timeout: timeout);
    if (res.statusCode != 200) return [];
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return [];
      final out = <PortalMyDevice>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          out.add(PortalMyDevice.fromJson(item));
        } else if (item is Map) {
          out.add(PortalMyDevice.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Mode and temperatures the portal cards already show.
  Future<List<Map<String, dynamic>>> fetchLiveStatus({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return [];
    final res = await _get(
      _u('/api/live-status'),
      headers: headers,
      timeout: timeout,
    );
    if (res.statusCode != 200) return [];
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return [];
      final out = <Map<String, dynamic>>[];
      for (final item in decoded) {
        if (item is Map) out.add(Map<String, dynamic>.from(item));
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Revoke this portal user's membership for one controller (re-link later).
  Future<void> unlinkMyDevice(
    String deviceId, {
    Duration timeout = requestTimeout,
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) {
      throw PortalApiException('Sign in to Online portal first.', 401);
    }
    final id = deviceId.trim();
    if (id.isEmpty) {
      throw PortalApiException('Controller id missing.', 400);
    }
    final res = await _post(
      _u('/api/my-devices/${Uri.encodeComponent(id)}/unlink'),
      headers: headers,
      body: '{}',
    ).timeout(timeout);
    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PortalApiException(_formatApiError(body, res.statusCode), res.statusCode);
    }
  }

  Future<Map<String, dynamic>> register({
    required String email,
    required String password,
    required String hostname,
    String? displayName,
    String? smokerAlias,
    String? phone,
    bool forceRebind = false,
  }) async {
    return _withLegacyHostnameRetry(
      hostname.trim(),
      (host) async {
        final res = await _post(
          _u('/api/register'),
          body: jsonEncode({
            'email': email.trim(),
            'password': password,
            'hostname': host,
            'force_rebind': forceRebind,
            if (displayName != null && displayName.trim().isNotEmpty)
              'display_name': displayName.trim(),
            if (smokerAlias != null && smokerAlias.trim().isNotEmpty)
              'smoker_alias': smokerAlias.trim(),
            if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
          }),
        );
        return _decode(res);
      },
    );
  }

  /// Request a portal password reset email. The reply is the same whether or
  /// not that address has an account.
  Future<String> forgotPassword(String email) async {
    final res = await _post(
      _u('/api/forgot-password'),
      body: jsonEncode({'email': email.trim()}),
    );
    final body = _decode(res);
    final msg = body['message']?.toString().trim() ?? '';
    if (msg.isNotEmpty) return msg;
    return 'If that account exists, a reset link is on its way. The link works for 1 hour.';
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
    String? hostname,
    String? smokerAlias,
    String? phone,
    bool forceRebind = false,
  }) async {
    final host = hostname?.trim() ?? '';
    if (host.isEmpty) {
      final res = await _post(
        _u('/api/login'),
        body: jsonEncode({
          'email': email.trim(),
          'password': password,
          'force_rebind': forceRebind,
          if (smokerAlias != null && smokerAlias.trim().isNotEmpty)
            'smoker_alias': smokerAlias.trim(),
          if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
        }),
      );
      return _decode(res);
    }
    return _withLegacyHostnameRetry(
      host,
      (h) async {
        final res = await _post(
          _u('/api/login'),
          body: jsonEncode({
            'email': email.trim(),
            'password': password,
            'force_rebind': forceRebind,
            'hostname': h,
            if (smokerAlias != null && smokerAlias.trim().isNotEmpty)
              'smoker_alias': smokerAlias.trim(),
            if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
          }),
        );
        return _decode(res);
      },
    );
  }

  /// Older VPS builds only accept 4-hex portal ids (e.g. …-3190 not …-d3190).
  Future<Map<String, dynamic>> _withLegacyHostnameRetry(
    String hostname,
    Future<Map<String, dynamic>> Function(String host) call,
  ) async {
    try {
      return await call(hostname);
    } on PortalApiException catch (e) {
      if (e.statusCode != 400 || !e.message.contains('Invalid 1-Pot hostname')) {
        rethrow;
      }
      final legacy = LanHost.legacyFourHexPortalId(hostname);
      if (legacy == null || legacy == hostname.toLowerCase()) rethrow;
      final creds = await call(legacy);
      creds['_portal_legacy_hostname'] = true;
      creds['_portal_hostname_requested'] = hostname;
      return creds;
    }
  }

  Future<bool> emailRegistered(String email) async {
    final status = await fetchAccountStatus(email);
    return status?.registered == true;
  }

  /// No password — used to sync email-verified after confirming in the browser.
  Future<PortalAccountStatus?> fetchAccountStatus(String email) async {
    final res = await _get(
      _u('/api/whoami?email=${Uri.encodeComponent(email.trim())}'),
    );
    if (res.statusCode != 200) return null;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return PortalAccountStatus(
        registered: decoded['registered'] == true,
        emailVerified: decoded['email_verified'] == true,
      );
    } catch (_) {}
    return null;
  }

  Map<String, dynamic> _decode(http.Response res) {
    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        body = decoded;
      }
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PortalApiException(
        _formatApiError(body, res.statusCode),
        res.statusCode,
      );
    }
    return body;
  }

  /// Published iOS app version. `ios` is null when the admin has not set one.
  Future<Map<String, dynamic>?> fetchAppLatest() async {
    final res = await _get(_u('/api/app/latest'));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) return null;
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return null;
    return decoded;
  }

  /// VPS catalog for one board hardware revision. Null when none is published.
  ///
  /// [deviceId] is the controller id (`cst1pot-` plus six hex digits). An
  /// assigned Development controller reads that channel only when this is set.
  Future<Map<String, dynamic>?> fetchFirmwareLatest(
    String hwRevision, {
    bool cacheBust = false,
    String? deviceId,
  }) async {
    final hw = hwRevision.trim();
    if (hw.isEmpty) return null;
    var uri = _u('/api/firmware/${Uri.encodeComponent(hw)}/latest.json');
    final query = <String, String>{};
    final id = (deviceId ?? '').trim().toLowerCase();
    if (id.isNotEmpty) query['device_id'] = id;
    if (cacheBust) {
      query['_'] = '${DateTime.now().millisecondsSinceEpoch}';
    }
    if (query.isNotEmpty) uri = uri.replace(queryParameters: query);
    final res = await _get(uri);
    if (res.statusCode == 404 || res.statusCode == 400) return null;
    if (res.statusCode != 200) return null;
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return null;
    return decoded;
  }

  /// Portal card label for one controller (`smoker_alias` or device id).
  Future<String?> portalLabelForDevice(
    String deviceId, {
    Duration timeout = renamePollTimeout,
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return null;
    final want = deviceId.trim().toLowerCase();
    if (want.isEmpty) return null;
    final devices = await fetchMyDevices(timeout: timeout);
    for (final d in devices) {
      if (d.deviceId.trim().toLowerCase() == want ||
          LanHost.deviceIdsMatch(d.deviceId, deviceId)) {
        return d.label;
      }
    }
    return null;
  }

  /// VPS All Temps JSON: chamber, set, bound integration probes + history points.
  Future<Map<String, dynamic>?> fetchAllTemps(
    String deviceId, {
    Duration timeout = requestTimeout,
    bool refresh = false,
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return null;
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final q = 'device=${Uri.encodeComponent(id)}'
        '${refresh ? '&refresh=1' : ''}';
    try {
      final res = await _get(
        _u('/meat-probes/all-temps.json?$q'),
        headers: headers,
        timeout: refresh ? const Duration(seconds: 45) : timeout,
      );
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// VPS probe graph JSON for the active controller (bound integrations).
  Future<Map<String, dynamic>?> fetchMeatProbesGraph(
    String deviceId, {
    Duration timeout = requestTimeout,
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return null;
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final res = await _get(
      _u('/meat-probes/graph.json?device=${Uri.encodeComponent(id)}'),
      headers: headers,
      timeout: timeout,
    );
    if (res.statusCode != 200) return null;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// VPS read login for this phone. Not the controller publish login.
  Future<Map<String, dynamic>?> fetchCloudAppReaderCreds(String deviceId) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return null;
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final res = await _post(
      _u('/api/my-devices/${Uri.encodeComponent(id)}/app-cloud-mqtt'),
      headers: headers,
      body: '{}',
    );
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// Broker login for the grill to upload telemetry (per controller hostname).
  Future<Map<String, dynamic>?> fetchGrillCloudMqttCreds(String deviceId) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return null;
    final id = deviceId.trim();
    if (id.isEmpty) return null;
    final res = await _post(
      _u('/api/my-devices/${Uri.encodeComponent(id)}/grill-cloud-mqtt'),
      headers: headers,
      body: '{}',
    );
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// Cook sessions for one controller, newest first.
  /// [signedIn] is false when there is no portal token or the token was rejected.
  Future<PortalCookList> fetchCookSessions(String deviceId) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return const PortalCookList.signedOut();
    final id = deviceId.trim();
    if (id.isEmpty) return const PortalCookList.ready([]);
    final res = await _get(
      _u('/api/devices/${Uri.encodeComponent(id)}/cook-sessions'),
      headers: headers,
    );
    if (res.statusCode == 401) return const PortalCookList.signedOut();
    if (res.statusCode == 403) {
      return const PortalCookList.failed(
        'This controller is not on your Online portal account.',
      );
    }
    if (res.statusCode != 200) {
      return const PortalCookList.failed('Could not load cooks.');
    }
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const PortalCookList.failed('Could not load cooks.');
      final out = <PortalCookSession>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          out.add(PortalCookSession.fromJson(item));
        } else if (item is Map) {
          out.add(PortalCookSession.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return PortalCookList.ready(out);
    } catch (_) {
      return const PortalCookList.failed('Could not load cooks.');
    }
  }

  /// Example recipes an account can copy. View only until [addExampleRecipes].
  Future<PortalRecipeList> fetchExampleLibrary() async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return const PortalRecipeList.signedOut();
    final res = await _get(_u('/api/recipe-library'), headers: headers);
    return _recipeList(res);
  }

  /// Copy checked library recipes onto this account. Null when the add lands.
  Future<String?> addExampleRecipes(List<String> ids) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return 'Sign in to the Online portal to add recipes.';
    if (ids.isEmpty) return 'Check at least one recipe.';
    final res = await _post(
      _u('/api/recipe-library/add'),
      headers: headers,
      body: jsonEncode({'ids': ids}),
    );
    if (res.statusCode == 200) return null;
    return _errorDetail(res, 'Could not add recipes.');
  }

  PortalRecipeList _recipeList(http.Response res) {
    if (res.statusCode == 401) return const PortalRecipeList.signedOut();
    if (res.statusCode != 200) {
      return const PortalRecipeList.failed('Could not load recipes.');
    }
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return const PortalRecipeList.failed('Could not load recipes.');
      final raw = decoded['recipes'];
      if (raw is! List) return const PortalRecipeList.failed('Could not load recipes.');
      final out = <PortalRecipe>[];
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          out.add(PortalRecipe.fromJson(item));
        } else if (item is Map) {
          out.add(PortalRecipe.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return PortalRecipeList.ready(out);
    } catch (_) {
      return const PortalRecipeList.failed('Could not load recipes.');
    }
  }

  String _errorDetail(http.Response res, String fallback) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) return detail.trim();
        if (detail is Map && detail['message'] is String) {
          final message = (detail['message'] as String).trim();
          if (message.isNotEmpty) return message;
        }
      }
    } catch (_) {}
    return fallback;
  }

  /// Create a recipe. [steps] is the editor form body, not the stored document.
  Future<PortalRecipeWriteResult> createRecipe(
    String name,
    List<Map<String, dynamic>> steps,
  ) {
    final bridge = haBridge;
    if (bridge != null) return bridge.saveRecipe(null, name, steps);
    return _writeRecipe(
      (headers) => _post(
        _u('/api/recipes'),
        headers: headers,
        body: jsonEncode({'name': name, 'steps': steps}),
      ),
      'Could not save the recipe.',
      signedOut: 'Sign in to the Online portal to save a recipe.',
    );
  }

  /// Replace the name and steps of a saved recipe. Same body as [createRecipe].
  Future<PortalRecipeWriteResult> updateRecipe(
    String id,
    String name,
    List<Map<String, dynamic>> steps,
  ) {
    final bridge = haBridge;
    if (bridge != null) return bridge.saveRecipe(id, name, steps);
    return _writeRecipe(
      (headers) => _patch(
        _u('/api/recipes/$id'),
        headers: headers,
        body: jsonEncode({'name': name, 'steps': steps}),
      ),
      'Could not save the recipe.',
      signedOut: 'Sign in to the Online portal to save a recipe.',
    );
  }

  /// Portal copy of one recipe. The result is the new recipe.
  Future<PortalRecipeWriteResult> duplicateRecipe(String id) {
    final bridge = haBridge;
    if (bridge != null) return bridge.duplicateRecipe(id);
    return _writeRecipe(
      (headers) => _post(
        _u('/api/recipes/$id/duplicate'),
        headers: headers,
        body: '{}',
      ),
      'Could not duplicate the recipe.',
      signedOut: 'Sign in to the Online portal to duplicate a recipe.',
    );
  }

  Future<PortalRecipeWriteResult> _writeRecipe(
    Future<http.Response> Function(Map<String, String> headers) send,
    String fallback, {
    required String signedOut,
  }) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return PortalRecipeWriteResult.fail(signedOut);
    try {
      final res = await send(headers);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return PortalRecipeWriteResult.ok(PortalRecipe.fromJson(decoded));
        }
        if (decoded is Map) {
          return PortalRecipeWriteResult.ok(
            PortalRecipe.fromJson(Map<String, dynamic>.from(decoded)),
          );
        }
      }
      return _writeFailure(res, fallback);
    } catch (_) {
      return PortalRecipeWriteResult.fail(fallback);
    }
  }

  PortalRecipeWriteResult _writeFailure(http.Response res, String fallback) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return PortalRecipeWriteResult.fail(detail.trim());
        }
        if (detail is Map) {
          final message = detail['message']?.toString().trim() ?? '';
          final step = detail['step'];
          final field = detail['field']?.toString();
          return PortalRecipeWriteResult.fail(
            message.isNotEmpty ? message : fallback,
            step: step is int ? step : (step is num ? step.toInt() : null),
            field: field != null && field.isNotEmpty ? field : null,
          );
        }
      }
    } catch (_) {}
    return PortalRecipeWriteResult.fail(fallback);
  }

  /// Remove one recipe from this account. Null when the portal deleted it.
  Future<String?> deleteRecipe(String id) async {
    final bridge = haBridge;
    if (bridge != null) return bridge.deleteRecipe(id);
    final headers = await _authHeaders();
    if (headers.isEmpty) return 'Sign in to the Online portal to delete a recipe.';
    final res = await http
        .delete(_u('/api/recipes/$id'), headers: headers)
        .timeout(requestTimeout);
    if (res.statusCode == 200) return null;
    return _errorDetail(res, 'Could not delete the recipe.');
  }

  /// Recipes saved on the signed-in Online portal account.
  Future<PortalRecipeList> fetchRecipes() async {
    final bridge = haBridge;
    if (bridge != null) return bridge.fetchRecipes();
    final headers = await _authHeaders();
    if (headers.isEmpty) return const PortalRecipeList.signedOut();
    final res = await _get(_u('/api/recipes'), headers: headers);
    return _recipeList(res);
  }

  /// Chamber and setpoint samples for one cook. Null when the portal rejects the token.
  Future<Map<String, dynamic>?> fetchCookSessionGraph(int sessionId) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return null;
    final res = await _get(
      _u('/api/cook-sessions/$sessionId/graph.json'),
      headers: headers,
    );
    if (res.statusCode != 200) return null;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// Portal display name for this controller (`smoker_alias` on the VPS).
  /// Returns false when the phone is not signed in. Throws when the server
  /// refuses the name.
  Future<bool> updateSmokerAlias(String deviceId, String smokerAlias) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return false;
    final id = deviceId.trim();
    final alias = smokerAlias.trim();
    if (id.isEmpty || alias.isEmpty) return false;
    final res = await _patch(
      _u('/api/my-devices/${Uri.encodeComponent(id)}/alias'),
      headers: headers,
      body: jsonEncode({'smoker_alias': alias}),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PortalApiException(_formatApiError({}, res.statusCode), res.statusCode);
    }
    return true;
  }

  Future<bool> registerPushPhone(Map<String, dynamic> body) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return false;
    final res = await _post(
      _u('/api/notify/register'),
      headers: headers,
      body: jsonEncode(body),
    );
    return res.statusCode >= 200 && res.statusCode < 300;
  }

  Future<void> reportAlertSeen(Map<String, dynamic> body) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return;
    await _post(
      _u('/api/notify/seen'),
      headers: headers,
      body: jsonEncode(body),
    );
  }

  Future<void> saveCloudAlerts(Map<String, dynamic> body) async {
    final headers = await _authHeaders();
    if (headers.isEmpty) return;
    await _post(
      _u('/api/notify/cloud-alerts'),
      headers: headers,
      body: jsonEncode(body),
    );
  }
}

String _formatApiError(Map<String, dynamic> body, int statusCode) {
  final raw = body['detail'];
  if (raw is String && raw.isNotEmpty) return raw;
  if (raw is List && raw.isNotEmpty) {
    return raw.map((e) => e.toString()).join(' ');
  }
  return 'HTTP $statusCode';
}

class PortalAccountStatus {
  const PortalAccountStatus({
    required this.registered,
    required this.emailVerified,
  });

  final bool registered;
  final bool emailVerified;
}

class PortalApiException implements Exception {
  PortalApiException(this.message, this.statusCode);
  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

class PortalCookList {
  const PortalCookList.ready(this.sessions)
      : signedIn = true,
        error = null;
  const PortalCookList.signedOut()
      : signedIn = false,
        sessions = const [],
        error = null;
  const PortalCookList.failed(this.error)
      : signedIn = true,
        sessions = const [];

  final bool signedIn;
  final List<PortalCookSession> sessions;
  final String? error;
}

class PortalCookSession {
  const PortalCookSession({
    required this.id,
    required this.startedAt,
    this.endedAt,
    this.durationS,
    this.status = '',
    this.sessionName,
    this.startMode,
    this.peakPitF,
  });

  final int id;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final int? durationS;
  final String status;
  final String? sessionName;
  final String? startMode;
  final double? peakPitF;

  String get title {
    final name = sessionName?.trim();
    if (name != null && name.isNotEmpty) return name;
    return '#$id';
  }

  factory PortalCookSession.fromJson(Map<String, dynamic> json) {
    DateTime? when(Object? raw) {
      final s = raw?.toString().trim() ?? '';
      if (s.isEmpty) return null;
      return DateTime.tryParse(s);
    }

    int? asInt(Object? raw) {
      if (raw is int) return raw;
      if (raw is num) return raw.toInt();
      return int.tryParse(raw?.toString() ?? '');
    }

    double? asDouble(Object? raw) {
      if (raw is num) return raw.toDouble();
      return double.tryParse(raw?.toString() ?? '');
    }

    return PortalCookSession(
      id: asInt(json['id']) ?? 0,
      startedAt: when(json['started_at']),
      endedAt: when(json['ended_at']),
      durationS: asInt(json['duration_s']),
      status: json['status']?.toString() ?? '',
      sessionName: json['session_name']?.toString(),
      startMode: json['start_mode']?.toString(),
      peakPitF: asDouble(json['peak_pit_f']),
    );
  }
}

class PortalRecipeList {
  const PortalRecipeList.ready(this.recipes)
      : signedIn = true,
        error = null;
  const PortalRecipeList.signedOut()
      : signedIn = false,
        recipes = const [],
        error = null;
  const PortalRecipeList.failed(this.error)
      : signedIn = true,
        recipes = const [];

  final bool signedIn;
  final List<PortalRecipe> recipes;
  final String? error;
}

class PortalRecipeWriteResult {
  const PortalRecipeWriteResult.ok(this.recipe)
      : message = null,
        step = null,
        field = null;
  const PortalRecipeWriteResult.fail(this.message, {this.step, this.field}) : recipe = null;

  final PortalRecipe? recipe;
  final String? message;

  /// 1-based step from the portal, when the rejection names one.
  final int? step;

  /// Form field from the portal (`setpoint_f`, `dur_s`, ...).
  final String? field;

  bool get ok => recipe != null;
}

class PortalRecipe {
  const PortalRecipe({
    required this.id,
    required this.name,
    required this.lines,
    this.steps = const [],
    this.system = false,
    this.updatedAt,
    this.cookCount = 0,
  });

  final String id;
  final String name;
  final List<String> lines;

  /// Stored schema-1 steps from the portal list. The editor reads these.
  final List<Map<String, dynamic>> steps;

  /// Copied from the admin library. Otherwise the account made it.
  final bool system;

  /// When the portal last saved this recipe.
  final DateTime? updatedAt;

  /// Cooks the portal has recorded for this recipe. 0 when it sent none.
  final int cookCount;

  /// Local wall time, `11/25/26 12:22 PM`. Empty when the portal sent no time.
  String get modifiedLabel {
    final at = updatedAt?.toLocal();
    if (at == null) return '';
    final yy = (at.year % 100).toString().padLeft(2, '0');
    final min = at.minute.toString().padLeft(2, '0');
    final h24 = at.hour;
    final ap = h24 >= 12 ? 'PM' : 'AM';
    var h = h24 % 12;
    if (h == 0) h = 12;
    return '${at.month}/${at.day}/$yy $h:$min $ap';
  }

  String get kindLabel => system ? 'System' : 'User';

  String get subtitle {
    if (lines.isEmpty) return 'No steps';
    if (lines.length == 1) return lines.first;
    return '${lines.length} steps  ${lines.first}';
  }

  /// Saved stamp, local, matching the controller list (`MM/DD/YY h:mm AM`).
  String? get savedStamp {
    final at = updatedAt?.toLocal();
    if (at == null) return null;
    final hour24 = at.hour;
    final ap = hour24 >= 12 ? 'PM' : 'AM';
    var hour = hour24 % 12;
    if (hour == 0) hour = 12;
    final minute = at.minute.toString().padLeft(2, '0');
    final month = at.month.toString().padLeft(2, '0');
    final day = at.day.toString().padLeft(2, '0');
    final year = (at.year % 100).toString().padLeft(2, '0');
    return '$month/$day/$year $hour:$minute $ap';
  }

  /// Loaded-recipe line: `Modified 11/12/26 3:03PM [4 cooks]`.
  String? get modifiedLine {
    final at = updatedAt?.toLocal();
    if (at == null) return null;
    final hour24 = at.hour;
    final ap = hour24 >= 12 ? 'PM' : 'AM';
    var hour = hour24 % 12;
    if (hour == 0) hour = 12;
    final minute = at.minute.toString().padLeft(2, '0');
    final month = at.month.toString().padLeft(2, '0');
    final day = at.day.toString().padLeft(2, '0');
    final year = (at.year % 100).toString().padLeft(2, '0');
    final n = cookCount < 0 ? 0 : cookCount;
    final word = n == 1 ? 'cook' : 'cooks';
    return 'Modified $month/$day/$year $hour:$minute$ap [$n $word]';
  }

  factory PortalRecipe.fromJson(Map<String, dynamic> json) {
    final timeline = <String>[];
    final rawTimeline = json['timeline'];
    if (rawTimeline is List) {
      for (final line in rawTimeline) {
        final text = line?.toString().trim() ?? '';
        if (text.isNotEmpty) timeline.add(text);
      }
    }
    final steps = <Map<String, dynamic>>[];
    final rawSteps = json['steps'];
    if (rawSteps is List) {
      for (final item in rawSteps) {
        if (item is Map<String, dynamic>) {
          steps.add(Map<String, dynamic>.from(item));
        } else if (item is Map) {
          steps.add(Map<String, dynamic>.from(item));
        }
      }
    }
    return PortalRecipe(
      id: json['id']?.toString() ?? '',
      name: (json['name']?.toString().trim().isNotEmpty ?? false)
          ? json['name'].toString().trim()
          : 'Recipe',
      lines: timeline,
      steps: steps,
      system: json['origin']?.toString() == 'system',
      updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? ''),
      cookCount: json['cook_count'] is num ? (json['cook_count'] as num).toInt() : 0,
    );
  }
}

class PortalMyDevice {
  const PortalMyDevice({
    required this.deviceId,
    this.smokerAlias,
    this.displayName,
    this.online = false,
  });

  final String deviceId;
  final String? smokerAlias;
  final String? displayName;
  final bool online;

  String get label {
    final alias = smokerAlias?.trim();
    if (alias != null && alias.isNotEmpty) return alias;
    final dn = displayName?.trim();
    if (dn != null && dn.isNotEmpty) return dn;
    return deviceId;
  }

  factory PortalMyDevice.fromJson(Map<String, dynamic> json) {
    return PortalMyDevice(
      deviceId: json['device_id']?.toString().trim() ?? '',
      smokerAlias: json['smoker_alias']?.toString(),
      displayName: json['display_name']?.toString(),
      online: json['online'] == true,
    );
  }
}
