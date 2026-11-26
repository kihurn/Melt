#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Melt.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/MeltApp" "$app/Contents/MacOS/Melt"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e dist/Melt.app ]]; then
    mv dist/Melt.app "$stage/previous.app"
fi
if ! mv "$app" dist/Melt.app; then
    if [[ -d "$stage/previous.app" ]]; then
        mv "$stage/previous.app" dist/Melt.app
    fi
    exit 1
fi
echo "$PWD/dist/Melt.app"
