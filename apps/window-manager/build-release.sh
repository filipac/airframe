#!/bin/bash
# Build a local, launchable app without installing anything or touching running managers.
set -euo pipefail
cd "$(dirname "$0")"

identity="${SIGN_ID:--}"
output="${AIRFRAME_RELEASE_DIR:-.release}"
scratch="${AIRFRAME_SCRATCH:-.build}"
switcher="${AIRFRAME_SWITCHER:-}"
companion="${AIRFRAME_COMPANION_BIN:-}"
mcp="${AIRFRAME_MCP_BIN:-}"
if [[ -n "$switcher" && ( ! -f "$switcher" || ! -x "$switcher" ) ]]; then
    echo "Expected a compiled executable at AIRFRAME_SWITCHER=$switcher" >&2
    exit 1
fi

swift=(swift)
if command -v swiftly >/dev/null 2>&1; then swift=(swiftly run swift); fi
build=(build -c release --scratch-path "$scratch" --disable-automatic-resolution)
info=resources/Info.plist
plutil -lint "$info"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
export SWIFTPM_MACOS_MIN_DEPLOYMENT_TARGET=14

mkdir -p "$output" "$scratch"
stage=$(mktemp -d "$output/.packaging.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Airframe.app"
macos="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$macos" "$resources/bin" "$stage/Airframe.iconset"

# Keep CLI, menu and plist versions in sync. The linker reads this section in Common/buildInfo.swift.
metadata="$(cd "$scratch" && pwd)/airframe-build-info.txt"
revision="${AIRFRAME_REVISION:-local}"
printf '%s\n' "$version" "$revision" "${revision:0:8}" > "$stage/metadata"
if ! cmp -s "$stage/metadata" "$metadata"; then cp "$stage/metadata" "$metadata"; fi
"${swift[@]}" "${build[@]}" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __aero_build -Xlinker "$metadata"
bin=$("${swift[@]}" "${build[@]}" --show-bin-path)
cp "$bin/AirframeApp" "$bin/airframe" "$macos/"
cp "$info" "$app/Contents/Info.plist"
cp docs/config-examples/default-config.toml docs/config-examples/airframe.json5 LICENSE.txt "$resources/"
cp -R legal "$resources/"
xcrun swift script/render-icon.swift "$stage/Airframe.iconset"
iconutil -c icns -o "$resources/Airframe.icns" "$stage/Airframe.iconset"

# Only children launched by Airframe get this compatibility PATH.
ln -s ../../MacOS/airframe "$resources/bin/airframe"
ln -s ../../MacOS/airframe "$resources/bin/aerospace"
if [[ -n "$switcher" ]]; then
    cp ../workspace-switcher/LICENSE "$resources/legal/third-party-license/LICENSE-workspace-switcher.txt"
    cp "$switcher" "$macos/aerospace-workspace-switcher"
    ln -s ../../MacOS/aerospace-workspace-switcher "$resources/bin/aerospace-workspace-switcher"
    codesign --force --timestamp=none --sign "$identity" "$macos/aerospace-workspace-switcher"
fi
if [[ -n "$mcp" ]]; then
    cp "$mcp" "$macos/airframe-mcp"
    mkdir -p "$resources/legal/mcp"
    for package in ../mcp-server/.build/checkouts/*; do
        [[ -d "$package" ]] || continue
        name=$(basename "$package")
        for file in "$package"/LICENSE* "$package"/NOTICE*; do
            if [[ -f "$file" ]]; then cp "$file" "$resources/legal/mcp/$name-$(basename "$file")"; fi
        done
    done
    codesign --force --timestamp=none --sign "$identity" "$macos/airframe-mcp"
fi
if [[ -n "$companion" ]]; then
    helper="$app/Contents/Helpers/AirframeCompanion.app"
    plist="$helper/Contents/Info.plist"
    mkdir -p "$helper/Contents/MacOS"
    cp ../companion/Info.plist "$plist"
    plutil -replace CFBundleIdentifier -string dev.pacurar.airframe.companion "$plist"
    plutil -replace CFBundleName -string "Airframe Companion" "$plist"
    plutil -replace CFBundleShortVersionString -string "$version" "$plist"
    plutil -replace CFBundleVersion -string "$(plutil -extract CFBundleVersion raw "$info")" "$plist"
    plutil -replace CFBundleDisplayName -string "Airframe Companion" "$plist"
    cp "$companion" "$helper/Contents/MacOS/aerospace-companion"
    ln -s ../../Helpers/AirframeCompanion.app/Contents/MacOS/aerospace-companion "$resources/bin/aerospace-companion"
    codesign --force --timestamp=none --sign "$identity" "$helper"
fi
codesign --force --timestamp=none --sign "$identity" "$macos/airframe"
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --deep --strict "$app"

# Publish only after compilation, icon rendering and signature validation succeeded.
if [[ -e "$output/Airframe.app" ]]; then mv "$output/Airframe.app" "$stage/previous.app"; fi
mv "$app" "$output/Airframe.app"
ln -sfn Airframe.app/Contents/MacOS/airframe "$output/airframe"
printf 'Built %s/Airframe.app and %s/airframe\n' "$output" "$output"
