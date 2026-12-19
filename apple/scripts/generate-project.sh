#!/bin/sh
# Regenerates LocalStudio.xcodeproj from project.yml (needs XcodeGen: brew install xcodegen)
set -e
cd "$(dirname "$0")/.."
xcodegen generate --quiet
# The schemes keep their old names, but the apps they build are called Underss
sed -i '' 's/BuildableName = "LocalStudioMac.app"/BuildableName = "Underss.app"/; s/BuildableName = "LocalStudioiOS.app"/BuildableName = "Underss.app"/' \
    LocalStudio.xcodeproj/xcshareddata/xcschemes/*.xcscheme
echo "Generated LocalStudio.xcodeproj"
