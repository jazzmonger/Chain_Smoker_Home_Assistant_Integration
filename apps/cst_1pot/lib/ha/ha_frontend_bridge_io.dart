/// Phone builds have no parent Home Assistant page.
class HaFrontendBridge {
  static String? lastProbeDetail;

  static String? entryIdFromParentSearch() => null;

  static HaFrontendBridge? tryFromParent() => null;

  static Future<HaParentAuthSnapshot?> parentAuthSnapshot() async => null;

  Future<dynamic> sendMessagePromise(Map<String, dynamic> message) async =>
      null;

  Future<void Function()> subscribeMessage(
    Map<String, dynamic> message,
    void Function(Map<String, dynamic> event) onEvent,
  ) async =>
      () {};
}

class HaParentAuthSnapshot {
  HaParentAuthSnapshot({
    required this.accessToken,
    this.refreshToken,
    required this.auth,
  });

  final String accessToken;
  final String? refreshToken;
  final Object auth;

  Future<String?> refreshAccessToken() async => null;
}
