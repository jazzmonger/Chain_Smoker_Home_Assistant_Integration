import '../portal_api.dart';

/// HA panel Recipes tab is read-only: portal list via integration, no catalog push.
Future<PortalRecipeList> loadHaRecipesReadOnly({
  required Future<PortalRecipeList> Function() fetchList,
}) async {
  return fetchList();
}