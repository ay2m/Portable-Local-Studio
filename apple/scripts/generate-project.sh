#!/bin/sh
# Regenerates Underss.xcodeproj from project.yml (needs XcodeGen: brew install xcodegen)
# Pass --resolve to also refresh Package.resolved after changing package requirements.
set -e
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$(dirname "$0")/.."

RESOLVED="Underss.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

xcodegen generate --quiet
# The targets are UnderssMac and UnderssiOS; the apps they build are both called Underss
sed -i '' 's/BuildableName = "UnderssMac.app"/BuildableName = "Underss.app"/; s/BuildableName = "UnderssiOS.app"/BuildableName = "Underss.app"/' \
    Underss.xcodeproj/xcshareddata/xcschemes/*.xcscheme

if [ "$1" = "--resolve" ]; then
    xcodebuild -resolvePackageDependencies -project Underss.xcodeproj -scheme UnderssMac
elif [ ! -f "$RESOLVED" ]; then
    echo "Warning: $RESOLVED is missing. Run '$0 --resolve' and commit Package.resolved." >&2
    exit 1
fi

echo "Generated Underss.xcodeproj"
