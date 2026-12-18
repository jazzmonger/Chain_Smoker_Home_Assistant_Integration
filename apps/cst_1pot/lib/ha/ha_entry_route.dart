/// Resolve HA sidebar `entry_id` for the embedded panel iframe.
abstract final class HaEntryRoute {
  static String? normalize(String? raw) {
    final t = raw?.trim();
    if (t == null || t.isEmpty) return null;
    return t;
  }

  static String? fromQueryMap(Map<String, String> params) =>
      normalize(params['entry_id']);

  static String? fromParentSearch(String? search) {
    if (search == null || search.isEmpty) return null;
    final q = search.startsWith('?') ? search : '?$search';
    return fromQueryMap(Uri.parse('http://local$q').queryParameters);
  }

  /// Prefer `entry_id` on the iframe URL; fall back to parent HA route search.
  static String? resolve(Uri iframeUri, String? parentSearch) {
    final fromIframe = fromQueryMap(iframeUri.queryParameters);
    if (fromIframe != null) return fromIframe;
    return fromParentSearch(parentSearch);
  }

  /// Append or replace `entry_id` on a panel static URL (for iframe load chain).
  static String panelUrlWithEntryId(String panelBaseUrl, String entryId) {
    final uri = Uri.parse(panelBaseUrl);
    final next = Map<String, String>.from(uri.queryParameters);
    final id = normalize(entryId);
    if (id == null) return uri.toString();
    next['entry_id'] = id;
    return uri.replace(queryParameters: next).toString();
  }
}