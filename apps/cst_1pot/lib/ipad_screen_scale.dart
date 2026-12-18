import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Scales the phone layout up to fill an iPad.
///
/// The app is tuned for an iPhone canvas (390 x 844). On iPad that same
/// layout was left at phone size, so type and controls stayed small on the
/// large glass. This lays the app out on a canvas at least that big, then
/// scales it uniformly until both edges meet the screen. iPhone and Android
/// are unchanged.
class IpadScreenScale extends StatelessWidget {
  const IpadScreenScale({super.key, required this.child});

  final Widget child;

  /// Shortest side at or above this is an iPad window, not a phone.
  static const tabletShortest = 600.0;

  /// iPhone layout this app is tuned for.
  static const phoneShort = 390.0;
  static const phoneLong = 844.0;

  /// Uniform scale that fills [screen], or null when [screen] is already
  /// phone-sized. The laid-out canvas is [screen] / scale, at least
  /// [phoneShort] on the short side and [phoneLong] on the long side.
  static double? scaleFor(Size screen) {
    if (screen.width <= 0 || screen.height <= 0) return null;
    if (!screen.width.isFinite || !screen.height.isFinite) return null;
    if (screen.shortestSide < tabletShortest) return null;
    final short = screen.shortestSide;
    final long = screen.longestSide;
    var scale = short / phoneShort;
    if (long / scale < phoneLong) scale = long / phoneLong;
    if (scale < 1.05) return null;
    return scale;
  }

  static bool get _applies =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    if (!_applies) return child;
    final mq = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return child;
        }
        final screen = Size(constraints.maxWidth, constraints.maxHeight);
        final scale = scaleFor(screen);
        if (scale == null) return child;
        final logical = Size(screen.width / scale, screen.height / scale);
        return FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: logical.width,
            height: logical.height,
            child: MediaQuery(
              data: mq.copyWith(
                size: logical,
                devicePixelRatio: mq.devicePixelRatio * scale,
                padding: mq.padding / scale,
                viewPadding: mq.viewPadding / scale,
                viewInsets: mq.viewInsets / scale,
                systemGestureInsets: mq.systemGestureInsets / scale,
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
