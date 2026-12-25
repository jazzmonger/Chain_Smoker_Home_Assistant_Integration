#!/usr/bin/env bash
# Publish CST 1 Pot to App Store Connect / TestFlight from this Mac.
#
# One-time setup (already done if the API key is in ~/.appstoreconnect):
#   The Admin key lives at ~/.appstoreconnect/private_keys/AuthKey_282HKW2XYA.p8
#   Config:               ~/.appstoreconnect/config.env
# Do not commit the .p8 or this key path into git.
#
# Usage:
#   ./scripts/publish_ios.sh                  bump build, archive, export IPA, upload
#   ./scripts/publish_ios.sh --build-only     bump + build IPA, do not upload
#   ./scripts/publish_ios.sh --skip-bump      keep current pubspec build number
#   ./scripts/publish_ios.sh --upload-only    upload an existing IPA
#   ./scripts/publish_ios.sh --register-bundle-id
#       Create the App ID (if needed) and enable Access Wi-Fi Information
#   ./scripts/publish_ios.sh --check          verify API access and app record
#
# Optional env / flags:
#   CST_IOS_BUILD_NAME=0.0.11   or  --build-name 0.0.11
#     App Store marketing version (x.y.z). Defaults to the numeric prefix of
#     pubspec.yaml (e.g. 0.0.1-beta1+108 -> 0.0.1).
#   CST_IOS_IPA=path/to/app.ipa  for --upload-only
#
# Store builds do NOT include dart_defines.devlog.json.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONFIG_FILE="${ASC_CONFIG_FILE:-$HOME/.appstoreconnect/config.env}"

DO_BUMP=1
DO_BUILD=1
DO_UPLOAD=1
REGISTER_ONLY=0
CHECK_ONLY=0
BUILD_NAME_OVERRIDE="${CST_IOS_BUILD_NAME:-}"

usage() {
  sed -n '2,28p' "$0"
  exit 0
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage ;;
    --build-only) DO_UPLOAD=0 ;;
    --skip-bump) DO_BUMP=0 ;;
    --upload-only) DO_BUILD=0; DO_BUMP=0 ;;
    --register-bundle-id) REGISTER_ONLY=1; DO_BUILD=0; DO_BUMP=0; DO_UPLOAD=0 ;;
    --check) CHECK_ONLY=1; DO_BUILD=0; DO_BUMP=0; DO_UPLOAD=0 ;;
    --build-name) BUILD_NAME_OVERRIDE="${2:?--build-name requires a value}"; shift ;;
    --build-name=*) BUILD_NAME_OVERRIDE="${1#--build-name=}" ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

if [[ -f "$CONFIG_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi

ASC_KEY_ID="${ASC_KEY_ID:-282HKW2XYA}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-7298ae10-a8f5-4f94-a5f4-84454bf76615}"
ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
ASC_TEAM_ID="${ASC_TEAM_ID:-4WU2CP9587}"
ASC_BUNDLE_ID="${ASC_BUNDLE_ID:-com.chainsmoker.cst1pot}"
ASC_APP_NAME="${ASC_APP_NAME:-CST 1 Pot}"

# Expand $HOME if the config used a quoted path.
eval ASC_KEY_PATH="$ASC_KEY_PATH"

EXPORT_PLIST="$APP_DIR/ios/ExportOptions-app-store.plist"
ARCHIVE_PATH="$APP_DIR/build/ios/archive/Runner.xcarchive"
EXPORT_DIR="$APP_DIR/build/ios/ipa"
WORKSPACE="$APP_DIR/ios/Runner.xcworkspace"

die() { echo "error: $*" >&2; exit 1; }

require_key() {
  [[ -f "$ASC_KEY_PATH" ]] || die "API key not found at $ASC_KEY_PATH"
  local mode
  mode="$(stat -f '%Lp' "$ASC_KEY_PATH" 2>/dev/null || stat -c '%a' "$ASC_KEY_PATH")"
  if [[ "$mode" != "600" && "$mode" != "400" ]]; then
    echo "warning: tightening permissions on API key (was $mode)" >&2
    chmod 600 "$ASC_KEY_PATH"
  fi
}

# Print a JWT to stdout; never logs the token.
asc_jwt() {
  require_key
  local out jwt
  out="$(mktemp)"
  if ! xcrun altool --generate-jwt --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --output-format json >"$out" 2>&1; then
    sed 's/eyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]*\.[A-Za-z0-9_-]*/<JWT>/g' "$out" >&2
    rm -f "$out"
    die "altool failed to generate a JWT"
  fi
  jwt="$(python3 -c 'import re,pathlib,sys; t=pathlib.Path(sys.argv[1]).read_text(); m=re.search(r"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", t); sys.stdout.write(m.group(0) if m else ""); sys.exit(0 if m else 1)' "$out")" || {
    rm -f "$out"
    die "could not parse JWT from altool output"
  }
  rm -f "$out"
  printf '%s' "$jwt"
}

# Usage: asc_api METHOD PATH [JSON_BODY]
# Prints: HTTP_CODE\nBODY
asc_api() {
  local method="$1" path="$2" body="${3:-}" jwt tmp
  jwt="$(asc_jwt)"
  tmp="$(mktemp)"
  if [[ -n "$body" ]]; then
    curl -sS -g -o "$tmp" -w "%{http_code}" \
      -X "$method" \
      -H "Authorization: Bearer $jwt" \
      -H "Accept: application/json" \
      -H "Content-Type: application/json" \
      -d "$body" \
      "https://api.appstoreconnect.apple.com$path"
  else
    curl -sS -g -o "$tmp" -w "%{http_code}" \
      -X "$method" \
      -H "Authorization: Bearer $jwt" \
      -H "Accept: application/json" \
      "https://api.appstoreconnect.apple.com$path"
  fi
  printf '\n'
  cat "$tmp"
  rm -f "$tmp"
  unset jwt
}

parse_http_and_body() {
  # Reads mixed "CODE\nBODY" from stdin; sets HTTP_CODE and HTTP_BODY.
  local raw
  raw="$(cat)"
  HTTP_CODE="$(printf '%s' "$raw" | head -n 1)"
  HTTP_BODY="$(printf '%s' "$raw" | tail -n +2)"
}

agreements_help() {
  cat >&2 <<'MSG'
App Store Connect API is blocked: a required agreement is missing or expired.

Sign the pending agreement(s), then re-run this script:
  https://appstoreconnect.apple.com/agreements
  https://appstoreconnect.apple.com/business
  https://developer.apple.com/account

After you accept them, the rest of publishing can proceed without signing in to Xcode.
MSG
}

app_record_help() {
  cat >&2 <<MSG
Apple's API cannot create a new App Store Connect app record. This is a one-time
manual step at https://appstoreconnect.apple.com/apps — click the + button, New App:

  Platform:          iOS
  Name:              CST 1 Pot
  Primary Language:  English (U.S.)  (or your preferred listing language)
  Bundle ID:         com.chainsmoker.cst1pot
  SKU:               cst1pot
  User Access:       Full Access

Name availability cannot be checked via the API; "CST 1 Pot" is the suggested name.
After the record exists, re-run ./scripts/publish_ios.sh to upload to TestFlight.
MSG
}

asc_check() {
  local raw code body
  echo "Checking App Store Connect API (key $ASC_KEY_ID)..." >&2
  raw="$(asc_api GET "/v1/apps?limit=50&filter[bundleId]=${ASC_BUNDLE_ID}")"
  parse_http_and_body <<<"$raw"
  code="$HTTP_CODE"
  body="$HTTP_BODY"
  if [[ "$code" == "403" ]] && grep -q 'REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED' <<<"$body"; then
    agreements_help
    return 3
  fi
  if [[ "$code" != "200" ]]; then
    echo "API GET /v1/apps failed: HTTP $code" >&2
    echo "$body" >&2
    return 1
  fi
  python3 -c '
import json,sys
data=json.loads(sys.argv[1])
apps=data.get("data") or []
if not apps:
    print("NO_APP")
    sys.exit(0)
for a in apps:
    attr=a.get("attributes") or {}
    print("APP", a.get("id"), attr.get("name"), attr.get("bundleId") or "")
' "$body"
}

register_bundle_id() {
  echo "Looking up bundle ID $ASC_BUNDLE_ID ..."
  local raw code body bid
  raw="$(asc_api GET "/v1/bundleIds?filter[identifier]=${ASC_BUNDLE_ID}&filter[platform]=IOS&limit=10")"
  parse_http_and_body <<<"$raw"
  code="$HTTP_CODE"
  body="$HTTP_BODY"
  if [[ "$code" == "403" ]] && grep -q 'REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED' <<<"$body"; then
    agreements_help
    return 3
  fi
  if [[ "$code" != "200" ]]; then
    echo "API GET /v1/bundleIds failed: HTTP $code" >&2
    echo "$body" >&2
    return 1
  fi
  bid="$(python3 -c 'import json,sys
data=json.loads(sys.argv[1])
ids=[a.get("id") for a in (data.get("data") or [])]
print(ids[0] if ids else "")
' "$body")"
  if [[ -z "$bid" ]]; then
    echo "Registering bundle ID $ASC_BUNDLE_ID (IOS, $ASC_APP_NAME)..."
    raw="$(asc_api POST /v1/bundleIds "$(python3 -c 'import json,os
print(json.dumps({"data":{"type":"bundleIds","attributes":{
  "identifier": os.environ["ASC_BUNDLE_ID"],
  "name": os.environ["ASC_APP_NAME"],
  "platform": "IOS",
}}}))
' )")"
    parse_http_and_body <<<"$raw"
    if [[ "$HTTP_CODE" != "201" ]]; then
      echo "Failed to create bundle ID: HTTP $HTTP_CODE" >&2
      echo "$HTTP_BODY" >&2
      return 1
    fi
    bid="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["data"]["id"])' "$HTTP_BODY")"
    echo "Created bundle ID resource $bid"
  else
    echo "Bundle ID already exists: $bid"
  fi

  echo "Ensuring ACCESS_WIFI_INFORMATION capability..."
  raw="$(asc_api GET "/v1/bundleIds/${bid}/bundleIdCapabilities?limit=200")"
  parse_http_and_body <<<"$raw"
  if [[ "$HTTP_CODE" != "200" ]]; then
    echo "Failed to list capabilities: HTTP $HTTP_CODE" >&2
    echo "$HTTP_BODY" >&2
    return 1
  fi
  local has
  has="$(python3 -c 'import json,sys
caps=json.loads(sys.argv[1]).get("data") or []
print("yes" if any((c.get("attributes") or {}).get("capabilityType")=="ACCESS_WIFI_INFORMATION" for c in caps) else "no")
' "$HTTP_BODY")"
  if [[ "$has" == "yes" ]]; then
    echo "ACCESS_WIFI_INFORMATION is already enabled."
  else
    raw="$(asc_api POST /v1/bundleIdCapabilities "$(python3 -c 'import json,sys
print(json.dumps({"data":{"type":"bundleIdCapabilities","attributes":{"capabilityType":"ACCESS_WIFI_INFORMATION"},"relationships":{"bundleId":{"data":{"type":"bundleIds","id":sys.argv[1]}}}}}))
' "$bid")")"
    parse_http_and_body <<<"$raw"
    if [[ "$HTTP_CODE" != "201" ]]; then
      echo "Failed to enable ACCESS_WIFI_INFORMATION: HTTP $HTTP_CODE" >&2
      echo "$HTTP_BODY" >&2
      return 1
    fi
    echo "Enabled ACCESS_WIFI_INFORMATION."
  fi

  local ent="$APP_DIR/ios/Runner/Runner.entitlements"
  if [[ -f "$ent" ]] && ! grep -q 'com.apple.developer.networking.wifi-info' "$ent"; then
    echo "Note: enable the 'Access Wi-Fi Information' entitlement in $ent"
    echo "      (com.apple.developer.networking.wifi-info = true) before the next device or store build that needs SSID access."
    echo "      This script does not edit the entitlements file automatically, so local development signing stays unchanged until you add it."
  fi
}

parse_pubspec_version() {
  python3 - <<'PY'
import re, pathlib, sys
text = pathlib.Path("pubspec.yaml").read_text()
m = re.search(r"^version:\s*([^\s#]+)", text, re.M)
if not m:
    sys.exit("no version: in pubspec.yaml")
ver = m.group(1)
if "+" in ver:
    name, num = ver.rsplit("+", 1)
else:
    name, num = ver, "0"
marketing = name.split("-", 1)[0]
print(f"{ver}\t{name}\t{marketing}\t{num}")
PY
}

bump_pubspec() {
  python3 - <<'PY'
import re, pathlib, sys
p = pathlib.Path("pubspec.yaml")
text = p.read_text()
m = re.search(r"^version:\s*([^\s#]+)", text, re.M)
if not m:
    sys.exit("no version: in pubspec.yaml")
ver = m.group(1)
if "+" in ver:
    name, num = ver.rsplit("+", 1)
    if not num.isdigit():
        sys.exit(f"non-numeric build number in {ver}")
    new_num = str(int(num) + 1)
    new = f"{name}+{new_num}"
else:
    name, new_num = ver, "1"
    new = f"{ver}+1"
marketing = name.split("-", 1)[0]
text, n = re.subn(r"^version:\s*[^\s#]+", f"version: {new}", text, count=1, flags=re.M)
if n != 1:
    sys.exit("failed to rewrite version in pubspec.yaml")
p.write_text(text)
print(f"{new}\t{marketing}\t{new_num}")
PY
}

auth_xcode_flags() {
  printf '%s\n' \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
}

build_ipa() {
  local marketing="$1" build_num="$2"
  require_key
  [[ -f "$EXPORT_PLIST" ]] || die "missing $EXPORT_PLIST"
  [[ -d "$WORKSPACE" ]] || die "missing $WORKSPACE — open/build the iOS project once first"

  echo "Preparing Flutter (build-name=$marketing build-number=$build_num)..."
  flutter pub get
  flutter build ios --release --config-only \
    --build-name="$marketing" \
    --build-number="$build_num"

  echo "Archiving with automatic signing + API key..."
  mkdir -p "$(dirname "$ARCHIVE_PATH")" "$EXPORT_DIR"
  rm -rf "$ARCHIVE_PATH"
  xcodebuild \
    -workspace "$WORKSPACE" \
    -scheme Runner \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_PATH" \
    $(auth_xcode_flags) \
    DEVELOPMENT_TEAM="$ASC_TEAM_ID" \
    CODE_SIGN_STYLE=Automatic \
    archive

  echo "Exporting App Store IPA..."
  rm -rf "$EXPORT_DIR"
  mkdir -p "$EXPORT_DIR"
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$EXPORT_PLIST" \
    $(auth_xcode_flags)

  local ipa
  ipa="$(find "$EXPORT_DIR" -maxdepth 1 -name '*.ipa' -print -quit)"
  [[ -n "$ipa" ]] || die "export succeeded but no .ipa was found in $EXPORT_DIR"
  echo "IPA: $ipa"
}

find_ipa() {
  if [[ -n "${CST_IOS_IPA:-}" ]]; then
    [[ -f "$CST_IOS_IPA" ]] || die "CST_IOS_IPA not found: $CST_IOS_IPA"
    echo "$CST_IOS_IPA"
    return
  fi
  local ipa
  ipa="$(find "$EXPORT_DIR" -maxdepth 1 -name '*.ipa' -print -quit || true)"
  [[ -n "$ipa" ]] || die "no IPA in $EXPORT_DIR (run without --upload-only first)"
  echo "$ipa"
}

upload_ipa() {
  local ipa="$1" raw code body found
  require_key
  echo "Confirming App Store Connect app record for $ASC_BUNDLE_ID..."
  raw="$(asc_api GET "/v1/apps?limit=50&filter[bundleId]=${ASC_BUNDLE_ID}")"
  parse_http_and_body <<<"$raw"
  code="$HTTP_CODE"
  body="$HTTP_BODY"
  if [[ "$code" == "403" ]] && grep -q 'REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED' <<<"$body"; then
    agreements_help
    exit 3
  fi
  if [[ "$code" != "200" ]]; then
    echo "API GET /v1/apps failed: HTTP $code" >&2
    echo "$body" >&2
    exit 1
  fi
  found="$(python3 -c 'import json,sys; print("yes" if (json.loads(sys.argv[1]).get("data") or []) else "no")' "$body")"
  if [[ "$found" != "yes" ]]; then
    app_record_help
    exit 4
  fi

  echo "Uploading $ipa with altool..."
  xcrun altool --upload-app --type ios -f "$ipa" \
    --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID"
  echo "Upload submitted. Processing in App Store Connect / TestFlight can take several minutes."
}

cd "$APP_DIR"

if [[ "$CHECK_ONLY" == 1 ]]; then
  set +e
  result="$(asc_check)"
  rc=$?
  set -e
  echo "$result"
  if [[ $rc -eq 0 && "$result" == NO_APP* ]]; then
    app_record_help
    exit 4
  fi
  exit $rc
fi

if [[ "$REGISTER_ONLY" == 1 ]]; then
  export ASC_BUNDLE_ID ASC_APP_NAME
  register_bundle_id
  exit $?
fi

PUB_VER=""
PUB_MARKETING=""
PUB_BUILD=""
if [[ "$DO_BUMP" == 1 ]]; then
  IFS=$'\t' read -r PUB_VER PUB_MARKETING PUB_BUILD < <(bump_pubspec)
  echo "Bumped pubspec version to $PUB_VER (App Store build $PUB_BUILD)."
  echo "Note: pubspec.yaml was edited locally and was not committed."
else
  local_line="$(parse_pubspec_version)"
  IFS=$'\t' read -r PUB_VER _ PUB_MARKETING PUB_BUILD <<<"$local_line"
  echo "Using existing pubspec version $PUB_VER (build $PUB_BUILD)."
fi

MARKETING="${BUILD_NAME_OVERRIDE:-$PUB_MARKETING}"
if [[ ! "$MARKETING" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
  die "App Store marketing version must be numeric x.y.z, got '$MARKETING'. Pass --build-name or CST_IOS_BUILD_NAME."
fi
if ! [[ "$PUB_BUILD" =~ ^[0-9]+$ ]]; then
  die "Build number must be an integer, got '$PUB_BUILD'."
fi

if [[ "$DO_BUILD" == 1 ]]; then
  build_ipa "$MARKETING" "$PUB_BUILD"
fi

if [[ "$DO_UPLOAD" == 1 ]]; then
  IPA="$(find_ipa)"
  upload_ipa "$IPA"
else
  if [[ "$DO_BUILD" == 1 ]]; then
    echo "Build-only: skipped upload. IPA is under $EXPORT_DIR"
  fi
fi
