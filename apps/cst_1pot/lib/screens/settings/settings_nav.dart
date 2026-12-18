import 'package:flutter/widgets.dart';

/// Opens Update firmware as Settings > Utilities > Update firmware.
///
/// Does nothing when that page is already on top, so a progress tick cannot
/// push a second copy.
void openSettingsFirmware(NavigatorState nav) {
  const firmware = '/settings/firmware';
  const utilities = '/settings/group/utilities';
  var topIsFirmware = false;
  nav.popUntil((route) {
    topIsFirmware = route.settings.name == firmware;
    return true;
  });
  if (topIsFirmware) return;
  nav.popUntil((route) => route.isFirst);
  nav.pushNamed(utilities);
  nav.pushNamed(firmware);
}
