/// Decides when the Recipes tab should switch to a newly running recipe.
///
/// Entering the tab still opens the running recipe (2.5.19). While the tab
/// stays visible, a *different* running identity (none→B or A→B) also opens
/// that recipe. Going back to the list while the *same* recipe is still
/// running does not reopen it. A stop or cancel does not navigate.
enum RecipeFollowDecision { none, open, banner }

class RecipeFollowController {
  /// Last running recipe we opened, or that the user dismissed while it was
  /// still running. Empty when nothing is being followed.
  String presentedId = '';

  /// Running id for which a dirty-editor banner is already on screen.
  String banneredId = '';

  void noteStopped() {
    presentedId = '';
    banneredId = '';
  }

  void noteOpened(String id) {
    presentedId = id.trim();
    banneredId = '';
  }

  static bool isRunning(String status) =>
      status.trim().toLowerCase() == 'running';

  static String bannerText(String name) {
    final n = name.trim().isEmpty ? 'Recipe' : name.trim();
    return '$n is now running';
  }

  RecipeFollowDecision evaluate({
    required bool enabled,
    required bool recipesVisible,
    required bool running,
    required String runningId,
    required bool editorDirty,
    required bool tabEnter,
    required bool alreadyShowingThisId,
  }) {
    if (!enabled || !recipesVisible) return RecipeFollowDecision.none;
    final id = runningId.trim();
    if (!running || id.isEmpty) {
      noteStopped();
      return RecipeFollowDecision.none;
    }
    if (alreadyShowingThisId) {
      presentedId = id;
      return RecipeFollowDecision.none;
    }
    // Same recipe the user already opened or dismissed, and they have not
    // left and re-entered the tab.
    if (!tabEnter && id == presentedId) {
      return RecipeFollowDecision.none;
    }
    if (editorDirty) {
      if (banneredId == id) return RecipeFollowDecision.none;
      banneredId = id;
      return RecipeFollowDecision.banner;
    }
    return RecipeFollowDecision.open;
  }
}