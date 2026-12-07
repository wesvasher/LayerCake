#!/bin/bash
# Builds a Release copy of LayerCake and packs it into a disk image, with a link to
# Applications to drag it onto. Prints the disk image's path.
#
# The app is signed ad hoc, not with a Developer ID, so it isn't notarized: the first
# time it's opened on another Mac, macOS asks to confirm in System Settings.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml)
DMG="build/LayerCake-$VERSION.dmg"

xcodegen generate --quiet
xcodebuild -project LayerCake.xcodeproj -scheme LayerCake -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build -quiet build

# Staged on the internal disk, so the external drive's ._ files don't end up inside.
STAGE=$(mktemp -d)
OUT=$(mktemp -d)
trap 'rm -rf "$STAGE" "$OUT"' EXIT
ditto --norsrc --noextattr --noqtn build/Build/Products/Release/LayerCake.app "$STAGE/LayerCake.app"
codesign --verify --deep --strict "$STAGE/LayerCake.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "LayerCake $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT/LayerCake.dmg" >/dev/null
cp "$OUT/LayerCake.dmg" "$DMG"
echo "$DMG"
