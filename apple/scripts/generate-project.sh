#!/bin/sh
# Regenerates Underss.xcodeproj from project.yml (needs XcodeGen: brew install xcodegen)
set -e
cd "$(dirname "$0")/.."
xcodegen generate --quiet
# The targets are UnderssMac and UnderssiOS; the apps they build are both called Underss
sed -i '' 's/BuildableName = "UnderssMac.app"/BuildableName = "Underss.app"/; s/BuildableName = "UnderssiOS.app"/BuildableName = "Underss.app"/' \
    Underss.xcodeproj/xcshareddata/xcschemes/*.xcscheme
echo "Generated Underss.xcodeproj"
