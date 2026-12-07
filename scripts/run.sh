#!/bin/zsh
# Regenerate the Xcode project, build LayerCake, and relaunch it.
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
xcodebuild -project LayerCake.xcodeproj -scheme LayerCake -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build -quiet build

APP="build/Build/Products/Debug/LayerCake.app"
pkill -x LayerCake 2>/dev/null && sleep 0.5 || true
open "$APP"
echo "Launched $APP"
