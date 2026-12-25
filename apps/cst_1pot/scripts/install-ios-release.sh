#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/apps/cst_1pot"
cd "$APP"
flutter pub get
DEVLOG_DEFINES=()
[[ -f dart_defines.devlog.json ]] && DEVLOG_DEFINES=(--dart-define-from-file=dart_defines.devlog.json)
flutter build ios --release "${DEVLOG_DEFINES[@]}"
echo "Open Xcode: $APP/ios/Runner.xcworkspace — Product > Run on your iPhone."
echo "To keep phone setup (tailnet IP, VPN state): ./scripts/ios-install-keep-data.sh"
echo "See DEV_IOS.md"
