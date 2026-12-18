/// Cook link transport: phone uses raw LAN MQTT; HA panel uses Home Assistant WebSocket.
abstract class GrillTransport {
  Future<void> connect();

  Future<void> close();

  bool get isConnected;

  Map<String, dynamic>? get latestLive;

  /// Stream of decoded `cst/live` JSON objects.
  Stream<Map<String, dynamic>> get liveStream;

  Future<void> publishCmd(Map<String, dynamic> fields);
}