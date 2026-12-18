/// Live subscription entry filter (no web / transport imports).
bool haGrillLiveEventAccepted({
  required String? activeEntryId,
  required String subscribedEntryId,
  required Map<dynamic, dynamic> event,
}) {
  if (activeEntryId != subscribedEntryId) return false;
  final evEntry = event['entry_id']?.toString();
  if (evEntry != null && evEntry.isNotEmpty && evEntry != subscribedEntryId) {
    return false;
  }
  return true;
}