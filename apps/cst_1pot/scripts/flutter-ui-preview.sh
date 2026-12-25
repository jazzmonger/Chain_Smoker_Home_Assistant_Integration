#!/usr/bin/env bash
# Home UI on iOS Simulator (hot reload). Default: iPhone SE (3rd generation).
#
# Usage:
#   ./scripts/flutter-ui-preview.sh          # boot SE + flutter run
#   ./scripts/flutter-ui-preview.sh stop
#
# Override device type:
#   CST_SIM_DEVICE_TYPE="iPhone-15-Pro" ./scripts/flutter-ui-preview.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PIDFILE="${TMPDIR:-/tmp}/cst1pot-ui-preview.pid"
LOG="${TMPDIR:-/tmp}/cst1pot-ui-preview.log"
SIM_NAME="${CST_SIM_NAME:-iPhone SE preview}"
DEVICE_TYPE="${CST_SIM_DEVICE_TYPE:-iPhone-SE-3rd-generation}"

cmd="${1:-start}"

stop_preview() {
  if [[ -f "$PIDFILE" ]]; then
    local pid
    pid="$(cat "$PIDFILE")"
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      echo "Stopped flutter preview (pid $pid)."
    fi
    rm -f "$PIDFILE"
  fi
}

ensure_runtime() {
  if ! xcrun simctl list runtimes 2>/dev/null | rg -q 'iOS'; then
    echo "No iOS Simulator runtime installed." >&2
    echo "Run: xcodebuild -downloadPlatform iOS" >&2
    echo "Then re-run this script." >&2
    exit 1
  fi
}

ensure_simulator() {
  ensure_runtime
  local udid
  udid="$(xcrun simctl list devices available 2>/dev/null | rg "$SIM_NAME" | rg -o '[0-9A-F-]{36}' | head -1 || true)"
  if [[ -z "$udid" ]]; then
    local runtime
    runtime="$(xcrun simctl list runtimes available 2>/dev/null | rg 'iOS' | head -1 | rg -o 'com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]+' || true)"
    if [[ -z "$runtime" ]]; then
      echo "Could not find an iOS simulator runtime." >&2
      exit 1
    fi
    echo "Creating simulator: $SIM_NAME ($DEVICE_TYPE)" >&2
    udid="$(xcrun simctl create "$SIM_NAME" "com.apple.CoreSimulator.SimDeviceType.$DEVICE_TYPE" "$runtime")"
  fi
  printf '%s\n' "$udid"
}

start_preview() {
  stop_preview
  open -a Simulator 2>/dev/null || true
  local udid
  udid="$(ensure_simulator)"
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b
  flutter pub get
  echo "Launching UI preview on $SIM_NAME ($udid)"
  echo "Log: $LOG"
  echo "Hot reload: save a Dart file while this runs, or press r in the flutter terminal."
  nohup flutter run -d "$udid" -t lib/dev/ui_preview_main.dart >>"$LOG" 2>&1 &
  echo $! >"$PIDFILE"
  echo "flutter run pid $(cat "$PIDFILE")"
}

case "$cmd" in
  start)
    start_preview
    ;;
  stop)
    stop_preview
    ;;
  *)
    echo "Usage: $0 start|stop" >&2
    exit 1
    ;;
esac
