#!/usr/bin/env bash
# Install release build on iPhone WITHOUT uninstalling (keeps prefs + tsnet state).
#
# Usage:
#   CST_IOS_DEVICE=JeffsiPhone ./scripts/ios-install-keep-data.sh
#
# Avoid `flutter install` when it prints "Uninstalling old version" — that wipes setup.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEVICE="${CST_IOS_DEVICE:-JeffsiPhone}"

flutter pub get
DEVLOG_DEFINES=()
[[ -f dart_defines.devlog.json ]] && DEVLOG_DEFINES=(--dart-define-from-file=dart_defines.devlog.json)
if ((${#DEVLOG_DEFINES[@]})); then
  flutter build ios --release "${DEVLOG_DEFINES[@]}"
else
  flutter build ios --release
fi
APP="$ROOT/build/ios/iphoneos/Runner.app"
if [[ ! -d "$APP" ]]; then
  echo "Missing $APP" >&2
  exit 1
fi

if xcrun devicectl device install app --help &>/dev/null; then
  echo "Installing via devicectl (keeps app data) -> $DEVICE"
  xcrun devicectl device install app --device "$DEVICE" "$APP"
  exit 0
fi

echo "devicectl not found; trying flutter install with prebuilt binary."
flutter install -d "$DEVICE" --use-application-binary="$APP"
