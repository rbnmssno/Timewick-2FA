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
icons="$stage/Timewick.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp "$bin" "$app/Contents/MacOS/Timewick"
cp Resources/Info.plist "$app/Contents/Info.plist"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" images/timewick.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((2 * size))
    sips -z "$double" "$double" images/timewick.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Timewick.icns"
identity="${TIMEWICK_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" --options runtime --entitlements Resources/Timewick.entitlements "$app"
codesign --verify --strict "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$name.zip"
if [[ -e "dist/$name.app" ]]; then mv "dist/$name.app" "$stage/previous.app"; fi
mv "$app" "dist/$name.app"
mv "$stage/$name.zip" "dist/$name.zip"
echo "Built dist/$name.app and dist/$name.zip"
