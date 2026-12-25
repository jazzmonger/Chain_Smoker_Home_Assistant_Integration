#!/usr/bin/env bash
# Build the locked website demo of the phone app (simulated cook, no backend).
# Same Flutter web pipeline as build-portal-web.sh; different entry point,
# compile-time DEMO=true, base href /demo/app/.
# Output: build/web-demo/ (the /demo/app/ tree for www.chainsmoker.net).
# The /demo/ frame page lives in portal/www/chainsmoker-company/demo/index.html.
# Deploys go through deploy-web-demo.sh, which builds from a committed copy.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/web-demo"
cd "$ROOT"
flutter pub get
flutter build web \
  --release \
  -t lib/demo_web_main.dart \
  --dart-define=DEMO=true \
  --no-web-resources-cdn \
  --base-href "/demo/app/" \
  -o "$OUT"
BUILD_ID="${CST_DEMO_BUILD_ID:-local-$(date -u +%Y%m%d%H%M%S)}"
printf '%s\n' "$BUILD_ID" > "$OUT/demo-build.txt"
python3 - "$OUT" "$BUILD_ID" <<'PY'
import pathlib, sys
out, build = pathlib.Path(sys.argv[1]), sys.argv[2]
index = out / "index.html"
text = index.read_text()
# Browser-level lock: the demo may only fetch its own files (plus Flutter's
# fallback fonts). Any call to a portal, MQTT, or device host is refused.
csp = ('<meta http-equiv="Content-Security-Policy" '
       'content="connect-src \'self\' blob: data: https://fonts.gstatic.com">\n'
       '  <meta name="robots" content="noindex">\n')
text = text.replace('<meta charset="UTF-8">', '<meta charset="UTF-8">\n  ' + csp, 1)
text = text.replace('Chain Smoker cook panel for Home Assistant.',
                    'Chain Smoker app demo with a simulated cook.')
text = text.replace('<title>Chain Smoker</title>', '<title>Chain Smoker app demo</title>')
text = text.replace(
    '<script src="flutter_bootstrap.js" async></script>',
    f'<script src="flutter_bootstrap.js?v={build}" async></script>',
)
# The stock web/index.html carries a Home Assistant iframe sizer. On iOS
# WebKit (every iPad/iPhone browser) it can leave the page 0 px tall, so the
# demo drops it and pins the page to its own frame instead.
start = text.find('<script>\n(function () {\n  var lastH')
if start >= 0:
    end = text.find('</script>', start) + len('</script>')
    text = text[:start] + text[end:]
text = text.replace(
    'background: #080A0C;\n    }',
    'background: #080A0C;\n    }\n    body { position: fixed; inset: 0; }',
    1,
)
# Let the /demo/ page see a start-up failure (same origin).
text = text.replace(
    '<script src="flutter_bootstrap.js',
    '<script>window.__demoErrors=[];addEventListener("error",function(e){__demoErrors.push(String(e.message||e))});'
    'addEventListener("unhandledrejection",function(e){__demoErrors.push(String(e.reason))});</script>\n  '
    '<script src="flutter_bootstrap.js',
    1,
)
if 'var lastH' in text:
    raise SystemExit("HA iframe sizer still in demo index.html")
index.write_text(text)
boot = out / "flutter_bootstrap.js"
boot_text = boot.read_text()
boot_text = boot_text.replace('"mainJsPath":"main.dart.js"', f'"mainJsPath":"main.dart.js?v={build}"')
boot.write_text(boot_text)
PY
# Not used by the demo; keep them off the public site.
rm -rf "$OUT/assets/assets/tailscale_key" "$OUT/assets/assets/tailscale_mock" "$OUT/ha_panel_frame.html"
if grep -q "connect-src" "$OUT/index.html"; then :; else echo "CSP not injected" >&2; exit 1; fi
echo "Wrote website demo to $OUT ($BUILD_ID)"
