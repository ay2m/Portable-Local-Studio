#!/bin/bash
# Builds signed Release archives of Underss for macOS and iOS into ./build/.
# Does NOT notarize, export or upload anything: see RELEASING.md for those steps.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/generate-project.sh
OUT="${1:-build}"
mkdir -p "$OUT"
xcodebuild -project Underss.xcodeproj -scheme UnderssMac -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$OUT/UnderssMac.xcarchive" archive
xcodebuild -project Underss.xcodeproj -scheme UnderssiOS -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/UnderssiOS.xcarchive" \
  -allowProvisioningUpdates archive
echo "Archives written to $OUT/"
