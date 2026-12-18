/// Web builds have no socket resolver.
Future<String?> lookupLanIpv4(String host) async => null;

/// Web builds cannot open the controller cook port.
Future<bool> controllerCookPortOpen(String host, {required bool split}) async {
  return false;
}
