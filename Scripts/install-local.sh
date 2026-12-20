#!/bin/zsh
# Build and install Device Studio for the current macOS user.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source_app="$root/build/Device Studio.app"
destination="${DEVICE_STUDIO_INSTALL_DIR:-$HOME/Applications}"
target="$destination/Device Studio.app"

if ! command -v xcrun >/dev/null 2>&1; then
  print -u2 'Xcode Command Line Tools are required. Run: xcode-select --install'
  exit 1
fi

"$root/Scripts/build-macos.sh"
mkdir -p "$destination"
stage="$(mktemp -d "$destination/.device-studio-install.XXXXXX")"
cleanup() { rm -rf "$stage"; }
trap cleanup EXIT

ditto "$source_app" "$stage/Device Studio.app"
codesign --verify --deep --strict "$stage/Device Studio.app"

if [[ -e "$target" ]]; then
  backup="$destination/Device Studio.backup-$(date +%Y%m%d-%H%M%S).app"
  mv "$target" "$backup"
  print "Previous app kept at: $backup"
fi
mv "$stage/Device Studio.app" "$target"
rmdir "$stage"
trap - EXIT
print "Installed: $target"

if [[ "${DEVICE_STUDIO_NO_OPEN:-0}" != "1" ]]; then
  open "$target"
fi
