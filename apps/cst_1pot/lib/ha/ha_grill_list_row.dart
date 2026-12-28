/// One row from `chain_smoker/list_grills` (HA WebSocket).
class HaGrillListRow {
  HaGrillListRow({
    required this.entryId,
    required this.displayName,
    required this.connected,
    this.deviceId = '',
    this.loaded = true,
    this.canRemove = true,
  });

  final String entryId;
  final String deviceId;
  final String displayName;
  final bool connected;
  final bool loaded;
  final bool canRemove;
}