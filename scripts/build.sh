#!/bin/bash
# Build the applications and local MCP server without modifying /Applications or the user's PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
export AIRFRAME_RELEASE_DIR="${AIRFRAME_RELEASE_DIR:-$root/dist}"
if [[ "$AIRFRAME_RELEASE_DIR" != /* ]]; then export AIRFRAME_RELEASE_DIR="$root/$AIRFRAME_RELEASE_DIR"; fi
for package in companion workspace-switcher mcp-server; do
    (cd "apps/$package" && swift build -c release --disable-automatic-resolution)
done
export AIRFRAME_COMPANION_BIN="$root/apps/companion/.build/release/aerospace-companion"
export AIRFRAME_MCP_BIN="$root/apps/mcp-server/.build/release/airframe-mcp"
export AIRFRAME_SWITCHER="$root/apps/workspace-switcher/.build/release/aerospace-workspace-switcher"
apps/window-manager/build-release.sh
bundle="$AIRFRAME_RELEASE_DIR/Airframe.app"
helper="$bundle/Contents/Helpers/AirframeCompanion.app/Contents/MacOS/aerospace-companion"
test "$("$helper" identity)" = dev.pacurar.airframe.companion.control
ln -sfn Airframe.app/Contents/MacOS/airframe-mcp "$AIRFRAME_RELEASE_DIR/airframe-mcp"
ln -sfn Airframe.app/Contents/Helpers/AirframeCompanion.app/Contents/MacOS/aerospace-companion "$AIRFRAME_RELEASE_DIR/airframe-companion"
"$AIRFRAME_RELEASE_DIR/airframe" doctor --config-path "$bundle/Contents/Resources/airframe.json5"
codesign --verify --deep --strict --verbose=1 "$bundle"
