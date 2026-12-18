import '../portal_api.dart';
import 'ha_websocket_client.dart';

/// Online portal calls for the HA panel, made by Home Assistant with the
/// portal session the integration saved. The browser has no portal session
/// and the portal blocks cross-origin calls.
class HaPortalBridge implements PortalHaBridge {
  HaPortalBridge(this._ws);

  final HaWebsocketClient _ws;

  Future<Map<String, dynamic>?> _call(
    String type, [
    Map<String, dynamic>? extra,
  ]) async {
    try {
      if (!_ws.isOpen) await _ws.connect();
      final resp = await _ws.sendCommand(type, extra: extra);
      final result = resp['result'];
      if (result is Map) return Map<String, dynamic>.from(result);
    } catch (_) {}
    return null;
  }

  PortalRecipeWriteResult _written(Map<String, dynamic>? r, String fallback) {
    if (r == null) return PortalRecipeWriteResult.fail(fallback);
    if (r['ok'] == true && r['recipe'] is Map) {
      return PortalRecipeWriteResult.ok(
        PortalRecipe.fromJson(Map<String, dynamic>.from(r['recipe'] as Map)),
      );
    }
    final step = r['step'];
    final field = r['field']?.toString();
    final message = r['message']?.toString().trim() ?? '';
    return PortalRecipeWriteResult.fail(
      message.isNotEmpty ? message : fallback,
      step: step is num ? step.toInt() : null,
      field: field != null && field.isNotEmpty ? field : null,
    );
  }

  @override
  Future<PortalRecipeWriteResult> saveRecipe(
    String? id,
    String name,
    List<Map<String, dynamic>> steps,
  ) async {
    final r = await _call('chain_smoker/portal_recipe_save', {
      'name': name,
      'steps': steps,
      if (id != null && id.isNotEmpty) 'recipe_id': id,
    });
    return _written(r, 'Could not save the recipe.');
  }

  @override
  Future<PortalRecipeWriteResult> duplicateRecipe(String id) async {
    final r = await _call('chain_smoker/portal_recipe_duplicate', {
      'recipe_id': id,
    });
    return _written(r, 'Could not duplicate the recipe.');
  }

  @override
  Future<String?> deleteRecipe(String id) async {
    try {
      if (!_ws.isOpen) await _ws.connect();
      final resp = await _ws.sendCommand(
        'chain_smoker/portal_recipe_delete',
        extra: {'recipe_id': id},
      );
      final result = resp['result'];
      if (result is! Map) return 'Home Assistant did not answer the delete.';
      if (result['ok'] == true) return null;
      final message = result['message']?.toString().trim() ?? '';
      return message.isNotEmpty ? message : 'Could not delete the recipe.';
    } catch (e) {
      final text = e.toString().replaceFirst('Bad state: ', '').trim();
      return text.isNotEmpty ? text : 'Could not delete the recipe.';
    }
  }

  @override
  Future<PortalRecipeList> fetchRecipes() async {
    final r = await _call('chain_smoker/recipes_list');
    if (r == null) return const PortalRecipeList.failed('Could not load recipes.');
    if (r['signed_in'] != true) return const PortalRecipeList.signedOut();
    final raw = (r['recipes'] as List?) ?? const [];
    final recipes = <PortalRecipe>[
      for (final row in raw)
        if (row is Map) PortalRecipe.fromJson(Map<String, dynamic>.from(row)),
    ].where((x) => x.id.isNotEmpty).toList();
    final err = r['portal_error']?.toString();
    if (recipes.isEmpty && err != null && err.isNotEmpty) {
      return PortalRecipeList.failed(err);
    }
    return PortalRecipeList.ready(recipes);
  }

  @override
  Future<String?> signedInAs() async {
    final r = await _call('chain_smoker/portal_status');
    if (r == null || r['connected'] == false || r['has_session'] != true) {
      return null;
    }
    final email = r['email']?.toString().trim() ?? '';
    return email.isEmpty ? 'the integration account' : email;
  }
}