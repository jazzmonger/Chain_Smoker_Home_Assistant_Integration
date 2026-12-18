#!/usr/bin/env bash
# Run a command with esphome_link.dart swapped to the HA panel export (same as web build).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINK_FILE="$ROOT/lib/esphome_link.dart"
LINK_BAK="$ROOT/lib/.esphome_link.dart.bak-ci"
restore() {
  if [[ -f "$LINK_BAK" ]]; then
    mv "$LINK_BAK" "$LINK_FILE"
  fi
}
trap restore EXIT
cp "$LINK_FILE" "$LINK_BAK"
cat >"$LINK_FILE" <<'EOF'
export 'esphome_link_impl.dart'
    if (dart.library.html) 'esphome_link_ha_panel.dart';
EOF
cd "$ROOT"
"$@"
restore
trap - EXIT