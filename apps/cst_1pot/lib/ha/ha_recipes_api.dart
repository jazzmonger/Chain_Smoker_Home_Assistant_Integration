import '../ha/ha_websocket_client.dart';
import '../portal_api.dart';

/// Home Assistant portal recipes for the embedded cook panel.
class HaRecipesApi {
  HaRecipesApi(this._ws);

  final HaWebsocketClient _ws;

  Future<PortalRecipeList> fetchRecipeList() async {
    if (!_ws.isOpen) await _ws.connect();
    final resp = await _ws.sendCommand('chain_smoker/recipes_list');
    final result = resp['result'];
    if (result is! Map) {
      return const PortalRecipeList.failed('Could not load recipes.');
    }
    final signedIn = result['signed_in'] == true;
    if (!signedIn) {
      return const PortalRecipeList.signedOut();
    }
    final err = result['portal_error']?.toString();
    final raw = (result['recipes'] as List?) ?? [];
    final recipes = <PortalRecipe>[
      for (final row in raw)
        if (row is Map<String, dynamic>)
          PortalRecipe.fromJson(row)
        else if (row is Map)
          PortalRecipe.fromJson(Map<String, dynamic>.from(row)),
    ].where((r) => r.id.isNotEmpty).toList();
    if (recipes.isEmpty && err != null && err.isNotEmpty) {
      return PortalRecipeList.failed(err);
    }
    return PortalRecipeList.ready(recipes);
  }

  Future<void> syncCatalogToGrill(String entryId) async {
    await _ws.sendCommand(
      'chain_smoker/recipes_sync_catalog',
      extra: {'entry_id': entryId},
    );
  }

  Future<void> deployRecipe({
    required String entryId,
    required String recipeId,
  }) async {
    await _ws.sendCommand(
      'chain_smoker/recipes_deploy',
      extra: {'entry_id': entryId, 'recipe_id': recipeId},
    );
  }
}