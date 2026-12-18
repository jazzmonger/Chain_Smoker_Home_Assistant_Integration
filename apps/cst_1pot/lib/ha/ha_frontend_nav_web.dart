import 'package:web/web.dart' as web;

/// Navigate the top Home Assistant window (the panel runs in an iframe).
void navigateHaFrontend(String path) {
  final dest = path.trim();
  if (dest.isEmpty) return;
  try {
    final top = web.window.top ?? web.window;
    top.history.pushState(null, '', dest);
    top.dispatchEvent(web.Event('location-changed'));
  } catch (_) {
    try {
      final top = web.window.top ?? web.window;
      top.location.href = dest;
    } catch (_) {}
  }
}