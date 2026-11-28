#!/bin/bash
# Assemble a signed Mac app and an archive for local distribution.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)/Timewick"
mkdir -p dist .build
stage="$(mktemp -d "$PWD/.build/timewick-package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
name="Timewick 2FA"
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Timewick"
cp Resources/Info.plist "$app/Contents/Info.plist"
# The icon is the Icon Composer document Resources/AppIcon.icon. actool turns it into Assets.car,
# which macOS draws with its own glass and its light and dark variants. actool hands the work to a
# background agent with its own working directory, so the paths are absolute. Without Xcode the
# prebuilt Resources/AppIcon.icns is used.
if ! xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$app/Contents/Resources" --platform macosx \
        --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist "$stage/icon.plist" >"$stage/actool.log" 2>&1; then
    echo "actool unavailable; using the prebuilt Resources/AppIcon.icns"
    cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
identity="${TIMEWICK_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" --options runtime --entitlements Resources/Timewick.entitlements "$app"
codesign --verify --strict "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$name.zip"
if [[ -e "dist/$name.app" ]]; then mv "dist/$name.app" "$stage/previous.app"; fi
mv "$app" "dist/$name.app"
mv "$stage/$name.zip" "dist/$name.zip"
echo "Built dist/$name.app and dist/$name.zip"
