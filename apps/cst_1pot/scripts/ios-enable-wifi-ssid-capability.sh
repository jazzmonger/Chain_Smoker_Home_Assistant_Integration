#!/usr/bin/env bash
# One-time Apple Developer step so iOS can read the joined Wi-Fi SSID.
# After enabling, rebuild and install the app on your iPhone.
set -euo pipefail
echo "Enable Access Wi-Fi Information for bundle id com.chainsmoker.cst1pot:"
echo "  1. https://developer.apple.com/account/resources/identifiers/list/bundleId"
echo "  2. Open com.chainsmoker.cst1pot -> Capabilities -> Access Wi-Fi Information -> Save"
echo "  3. In Xcode (Runner target -> Signing & Capabilities), confirm the capability appears"
echo "     (or let automatic signing refresh the provisioning profile)."
echo ""
echo "Then from apps/cst_1pot:"
echo "  flutter build ios --release"
echo "  flutter install -d JeffsiPhone"
