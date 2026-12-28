import 'package:flutter/material.dart';

import '../cook_theme.dart';

class HaGrillRow {
  const HaGrillRow({
    required this.entryId,
    required this.displayName,
    required this.connected,
    this.loaded = true,
    this.canDelete = true,
  });

  final String entryId;
  final String displayName;
  final bool connected;
  final bool loaded;
  final bool canDelete;
}

class HaGrillPickerScreen extends StatefulWidget {
  const HaGrillPickerScreen({
    super.key,
    required this.grills,
    required this.onPick,
    this.onDelete,
    this.canDelete = true,
  });

  final List<HaGrillRow> grills;
  final void Function(String entryId) onPick;
  final Future<void> Function(String entryId)? onDelete;
  final bool canDelete;

  @override
  State<HaGrillPickerScreen> createState() => _HaGrillPickerScreenState();
}

class _HaGrillPickerScreenState extends State<HaGrillPickerScreen> {
  late List<HaGrillRow> _grills;
  String? _deletingEntryId;

  @override
  void initState() {
    super.initState();
    _grills = List<HaGrillRow>.of(widget.grills);
  }

  @override
  void didUpdateWidget(covariant HaGrillPickerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.grills, widget.grills)) {
      _grills = List<HaGrillRow>.of(widget.grills);
    }
  }

  bool _rowCanDelete(HaGrillRow row) =>
      widget.onDelete != null && widget.canDelete && row.canDelete;

  Future<void> _confirmDelete(HaGrillRow row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete controller'),
        content: Text('Remove "${row.displayName}" from Home Assistant?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final onDelete = widget.onDelete;
    if (onDelete == null) return;
    setState(() => _deletingEntryId = row.entryId);
    try {
      await onDelete(row.entryId);
      if (!mounted) return;
      setState(() {
        _grills.removeWhere((g) => g.entryId == row.entryId);
        _deletingEntryId = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _deletingEntryId = null);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(err.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CookTheme.bgTop,
      appBar: AppBar(
        title: const Text('Choose controller'),
        backgroundColor: CookTheme.bgTop,
      ),
      body: _grills.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No Chain Smoker controllers in Home Assistant.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _grills.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final g = _grills[i];
                final deleting = _deletingEntryId == g.entryId;
                return ListTile(
                  tileColor: CookTheme.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  title: Text(g.displayName),
                  subtitle: Text(
                    !g.loaded
                        ? 'Starting up'
                        : g.connected
                        ? 'Connected'
                        : 'Offline',
                  ),
                  trailing: _rowCanDelete(g)
                      ? deleting
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: 'Delete controller',
                                onPressed: _deletingEntryId != null
                                    ? null
                                    : () => _confirmDelete(g),
                              )
                      : null,
                  onTap: deleting ? null : () => widget.onPick(g.entryId),
                );
              },
            ),
    );
  }
}
