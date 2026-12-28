#!/usr/bin/env bash
# Build Flutter HA sidebar panel into custom_components/chain_smoker/www/panel
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$ROOT/../.." && pwd)"
OUT="$REPO/custom_components/chain_smoker/www/panel"
LINK_FILE="$ROOT/lib/esphome_link.dart"
LINK_BAK="$ROOT/lib/.esphome_link.dart.bak"
cd "$ROOT"

restore_link() {
  if [[ -f "$LINK_BAK" ]]; then
    mv "$LINK_BAK" "$LINK_FILE"
  fi
}
trap restore_link EXIT

flutter pub get

cp "$LINK_FILE" "$LINK_BAK"
cat >"$LINK_FILE" <<'EOF'
export 'esphome_link_impl.dart'
    if (dart.library.html) 'esphome_link_ha_panel.dart';
EOF

flutter build web \
  --release \
  --no-web-resources-cdn \
  -t lib/ha_panel_main.dart \
  --base-href "/chain_smoker_panel/"

# Keep the tracked README; Flutter's web output does not include it.
README_BAK="$(mktemp)"
if [[ -f "$OUT/README.txt" ]]; then
  cp "$OUT/README.txt" "$README_BAK"
elif git -C "$REPO" show HEAD:custom_components/chain_smoker/www/panel/README.txt >"$README_BAK" 2>/dev/null; then
  :
fi

rm -rf "$OUT"
mkdir -p "$OUT"
cp -R build/web/* "$OUT/"
if [[ -s "$README_BAK" ]]; then
  cp "$README_BAK" "$OUT/README.txt"
fi
rm -f "$README_BAK"

FRAME_SRC="$ROOT/web/ha_panel_frame.html"
if [[ -f "$FRAME_SRC" ]]; then
  cp "$FRAME_SRC" "$OUT/ha_panel_frame.html"
fi

# Phone Tailscale wizard assets (mock admin page, keys automation) are not used
# by ha_panel_main; strip them from the public HA integration bundle.
rm -rf "$OUT/assets/assets/tailscale_key" "$OUT/assets/assets/tailscale_mock"

_assert_ha_panel_no_tailscale_test_assets() {
  local panel="$1"
  local hit
  hit="$(find "$panel" \( -type d -name tailscale_key -o -type d -name tailscale_mock \) 2>/dev/null | head -1 || true)"
  if [[ -n "$hit" ]]; then
    echo "HA panel still contains Tailscale test asset tree: $hit" >&2
    exit 1
  fi
  if [[ -d "$panel/assets" ]]; then
    if grep -rq 'tskey-' "$panel/assets" 2>/dev/null; then
      echo "HA panel assets/ still contains a tskey- literal (Tailscale test helper)" >&2
      grep -rl 'tskey-' "$panel/assets" >&2 || true
      exit 1
    fi
  fi
}
_assert_ha_panel_no_tailscale_test_assets "$OUT"

_assert_ha_panel_local_canvaskit() {
  local panel="$1"
  local bootstrap="$panel/flutter_bootstrap.js"
  if [[ ! -f "$bootstrap" ]]; then
    echo "HA panel is missing flutter_bootstrap.js" >&2
    exit 1
  fi
  if [[ ! -f "$panel/canvaskit/canvaskit.js" || ! -f "$panel/canvaskit/canvaskit.wasm" ]]; then
    echo "HA panel is missing bundled canvaskit/canvaskit.js or canvaskit.wasm" >&2
    exit 1
  fi
  # The loader source still mentions the CDN URL as the fallback when
  # useLocalCanvasKit is unset. The build config is what selects the bundled copy.
  if ! grep -q '"useLocalCanvasKit":true' "$bootstrap"; then
    echo "flutter_bootstrap.js does not set useLocalCanvasKit" >&2
    exit 1
  fi
  if grep -q 'canvasKitBaseUrl:[[:space:]]*"https://www.gstatic.com' "$bootstrap"; then
    echo "flutter_bootstrap.js still points canvasKitBaseUrl at gstatic.com" >&2
    exit 1
  fi
}
_assert_ha_panel_local_canvaskit "$OUT"

BRAND_ICON="$REPO/custom_components/chain_smoker/brand/icon.png"
if [[ -f "$BRAND_ICON" ]]; then
  cp "$BRAND_ICON" "$OUT/favicon.png"
  for size in 192 512; do
    if [[ -d "$OUT/icons" ]]; then
      cp "$BRAND_ICON" "$OUT/icons/Icon-${size}.png"
      cp "$BRAND_ICON" "$OUT/icons/Icon-maskable-${size}.png"
    elif [[ -d "$OUT/app_icons" ]]; then
      cp "$BRAND_ICON" "$OUT/app_icons/Icon-${size}.png"
      cp "$BRAND_ICON" "$OUT/app_icons/Icon-maskable-${size}.png"
    fi
  done
fi

# Home Assistant /config Samba rejects a folder named "icons".
if [[ -d "$OUT/icons" ]]; then
  mv "$OUT/icons" "$OUT/app_icons"
  for f in index.html manifest.json flutter_service_worker.js; do
    if [[ -f "$OUT/$f" ]]; then
      perl -pi -e 's|icons/|app_icons/|g' "$OUT/$f"
    fi
  done
fi

# Cache-bust: HA serves www/panel without Cache-Control, so browsers can reuse an
# old main.dart.js for hours after a deploy. Version the load chain
# (iframe index.html?v= -> flutter_bootstrap.js?v= -> main.dart.js?v=).
# Include index.html so host CSS/JS-only changes still cache-bust the iframe URL.
BUILD_ID="$(cat "$OUT/main.dart.js" "$OUT/index.html" | shasum -a 256 | cut -c1-12)"
perl -pi -e "s|src=\"flutter_bootstrap.js\"|src=\"flutter_bootstrap.js?v=${BUILD_ID}\"|" "$OUT/index.html"
perl -pi -e "s|\"main\.dart\.js\"|\"main.dart.js?v=${BUILD_ID}\"|g" "$OUT/flutter_bootstrap.js"
printf '%s\n' "$BUILD_ID" >"$OUT/build_id.txt"
grep -q "flutter_bootstrap.js?v=${BUILD_ID}" "$OUT/index.html"
grep -q "main.dart.js?v=${BUILD_ID}" "$OUT/flutter_bootstrap.js"
echo "Panel build id ${BUILD_ID}"

restore_link
trap - EXIT

du -sh "$OUT" || true
echo "Wrote HA panel web bundle to $OUT"