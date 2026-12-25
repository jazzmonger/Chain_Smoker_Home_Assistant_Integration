#!/usr/bin/env bash
# Build Flutter web live view into portal/api/app/static/flutter-app-portal
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/../../portal/api/app/static/flutter-app-portal"
cd "$ROOT"
flutter pub get
flutter build web \
  --release \
  -t lib/portal_web_main.dart \
  --base-href "/1pot/live/"
rm -rf "$OUT"
mkdir -p "$OUT"
cp -R build/web/* "$OUT/"
BUILD_ID="$(date -u +%Y%m%d%H%M%S)"
printf '%s\n' "$BUILD_ID" > "$OUT/live-build.txt"
python3 - "$OUT" "$BUILD_ID" <<'PY'
import pathlib, sys
out, build = pathlib.Path(sys.argv[1]), sys.argv[2]
index = out / "index.html"
text = index.read_text()
text = text.replace(
    '<script src="flutter_bootstrap.js" async></script>',
    "<script>\n"
    "    (function () {\n"
    f"      var v = \"{build}\";\n"
    "      var q = new URLSearchParams(location.search);\n"
    "      if (q.get(\"v\") !== v) {\n"
    "        q.set(\"v\", v);\n"
    "        location.replace(location.pathname + \"?\" + q.toString());\n"
    "      }\n"
    "    })();\n"
    "  </script>\n"
    f"  <script src=\"flutter_bootstrap.js?v={build}\" async></script>",
)
index.write_text(text)
boot = out / "flutter_bootstrap.js"
boot_text = boot.read_text()
boot_text = boot_text.replace('"mainJsPath":"main.dart.js"', f'"mainJsPath":"main.dart.js?v={build}"')
boot.write_text(boot_text)
PY
echo "Wrote portal Flutter web to $OUT ($BUILD_ID)"
