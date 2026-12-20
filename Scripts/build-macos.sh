#!/bin/zsh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/Device Studio.app"
cache="${TMPDIR:-/tmp}/device-studio-swift-cache"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$cache"
cp "$root/App/Info.plist" "$app/Contents/Info.plist"
xcrun swiftc -module-cache-path "$cache" "$root"/Sources/*.swift -o "$app/Contents/MacOS/DeviceStudio"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
