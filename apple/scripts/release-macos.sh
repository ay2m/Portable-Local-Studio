#!/bin/bash
# Builds, Developer-ID-signs, notarizes and staples Underss for download outside the App Store.
# Prerequisites (one time, done by the account owner):
#   1. A "Developer ID Application" certificate in the login keychain (Xcode > Settings > Accounts > Manage Certificates).
#   2. A notary profile:  xcrun notarytool store-credentials underss-notary
# Usage: scripts/release-macos.sh [notary-profile]   (default profile: underss-notary)
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE="${1:-underss-notary}"
OUT=build/release
rm -rf "$OUT" && mkdir -p "$OUT"

security find-identity -v -p codesigning | grep -q "Developer ID Application" \
  || { echo "No 'Developer ID Application' certificate in the keychain. See RELEASING.md." >&2; exit 1; }
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
  || { echo "Notary profile '$PROFILE' not found. Run: xcrun notarytool store-credentials $PROFILE" >&2; exit 1; }

scripts/generate-project.sh
xcodebuild -project Underss.xcodeproj -scheme UnderssMac -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$OUT/UnderssMac.xcarchive" archive
xcodebuild -exportArchive -archivePath "$OUT/UnderssMac.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions-DeveloperID.plist -exportPath "$OUT/export"

APP="$OUT/export/Underss.app"
ditto -c -k --keepParent "$APP" "$OUT/Underss.zip"
xcrun notarytool submit "$OUT/Underss.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose "$APP"
ditto -c -k --keepParent "$APP" "$OUT/Underss-notarized.zip"
echo "Ready to distribute: $OUT/Underss-notarized.zip"
