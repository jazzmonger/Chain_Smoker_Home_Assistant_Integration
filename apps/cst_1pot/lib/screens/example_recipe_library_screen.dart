import 'dart:async';

import 'package:flutter/material.dart';

import '../cook_theme.dart';
import '../portal_api.dart';
import '../widgets/cst_settings_list.dart';

/// Multi-select browser for the admin example recipe library.
class ExampleRecipeLibraryScreen extends StatefulWidget {
  const ExampleRecipeLibraryScreen({super.key});

  @override
  State<ExampleRecipeLibraryScreen> createState() => _ExampleRecipeLibraryScreenState();
}

class _ExampleRecipeLibraryScreenState extends State<ExampleRecipeLibraryScreen> {
  final _api = PortalApi();
  final _picked = <String>{};
  PortalRecipeList? _list;
  var _loading = true;
  var _adding = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _status = null;
    });
    try {
      final list = await _api.fetchExampleLibrary();
      if (!mounted) return;
      setState(() {
        _list = list;
        _loading = false;
        if (!list.signedIn) {
          _status = 'Sign in to the Online portal to add recipes.';
        } else if (list.error != null) {
          _status = list.error;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = 'Could not load example recipes.';
      });
    }
  }

  Future<void> _add() async {
    if (_picked.isEmpty || _adding) {
      setState(() => _status = 'Check at least one recipe.');
      return;
    }
    setState(() {
      _adding = true;
      _status = null;
    });
    try {
      final err = await _api.addExampleRecipes(_picked.toList());
      if (!mounted) return;
      if (err != null) {
        setState(() {
          _adding = false;
          _status = err;
        });
        return;
      }
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _adding = false;
        _status = 'Could not add recipes.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final recipes = _list?.recipes ?? const <PortalRecipe>[];
    return GxSettingsScaffold(
      path: const ['Recipes', 'Example library'],
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: CookTheme.pageGradient),
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      children: [
                        Text(
                          'Example recipes',
                          style: TextStyle(
                            color: CookTheme.fg,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _status ??
                              (recipes.isEmpty
                                  ? 'No example recipes yet.'
                                  : 'Check the recipes you want, then add them to this account.'),
                          style: TextStyle(color: CookTheme.muted, fontSize: 14, height: 1.35),
                        ),
                        const SizedBox(height: 12),
                        for (final recipe in recipes)
                          CheckboxListTile(
                            value: _picked.contains(recipe.id),
                            activeColor: CookTheme.tint,
                            checkColor: CookTheme.bgTop,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              recipe.name,
                              style: TextStyle(
                                color: CookTheme.fg,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              recipe.modifiedLabel.isEmpty
                                  ? 'System · ${recipe.subtitle}'
                                  : 'System · ${recipe.modifiedLabel} · ${recipe.subtitle}',
                              style: TextStyle(color: CookTheme.tint, fontSize: 13, height: 1.3),
                            ),
                            onChanged: _adding
                                ? null
                                : (on) {
                                    setState(() {
                                      if (on == true) {
                                        _picked.add(recipe.id);
                                      } else {
                                        _picked.remove(recipe.id);
                                      }
                                    });
                                  },
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _adding || recipes.isEmpty ? null : () => unawaited(_add()),
                  style: FilledButton.styleFrom(
                    backgroundColor: CookTheme.tint,
                    foregroundColor: CookTheme.bgTop,
                    disabledBackgroundColor: CookTheme.card,
                    disabledForegroundColor: CookTheme.muted,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text(_adding ? 'Adding...' : 'Add to account'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
