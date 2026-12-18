/// Blocks grill [send_cmd] while HA panel demo mode is on.
class HaDemoPublishGuard {
  var demoPaused = false;
  int transportPublishCalls = 0;

  Future<void> publish({
    required Map<String, dynamic> fields,
    required Future<void> Function(Map<String, dynamic> fields) simulate,
    required Future<void> Function(Map<String, dynamic> fields) transport,
  }) async {
    if (demoPaused) {
      await simulate(fields);
      return;
    }
    transportPublishCalls++;
    await transport(fields);
  }
}