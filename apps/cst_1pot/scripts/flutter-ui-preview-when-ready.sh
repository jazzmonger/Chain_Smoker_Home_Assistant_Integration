#!/usr/bin/env bash
# Wait for iOS Simulator runtime, then start flutter-ui-preview.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOG="${TMPDIR:-/tmp}/cst1pot-ui-preview-when-ready.log"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) waiting for iOS Simulator runtime..." >>"$LOG"

while true; do
  if xcrun simctl list runtimes 2>/dev/null | rg -q 'iOS'; then
    break
  fi
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) runtime not ready; sleeping 120s" >>"$LOG"
  sleep 120
done

echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) runtime found; starting UI preview" >>"$LOG"
exec "$ROOT/scripts/flutter-ui-preview.sh" >>"$LOG" 2>&1
