#!/bin/bash
# Installs or updates DeskGlow from its GitHub release, then opens it.
set -euo pipefail
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "DeskGlow needs a Mac with an Apple chip."; exit 1; }
tmp=$(mktemp -d)
trap 'hdiutil detach "$tmp/disk" -quiet 2>/dev/null || true; rm -rf "$tmp"' EXIT
echo "Downloading DeskGlow..."
if ! curl -fsSL -o "$tmp/DeskGlow.dmg" https://github.com/EpilogueChd/DeskGlow/releases/download/v1.0/DeskGlow.dmg; then
  # Only needed while the repository is private
  command -v gh >/dev/null && gh release download v1.0 -R EpilogueChd/DeskGlow -p DeskGlow.dmg -D "$tmp" ||
    { echo "Could not download it. Is the repository public?"; exit 1; }
fi
mkdir "$tmp/disk"
hdiutil attach "$tmp/DeskGlow.dmg" -mountpoint "$tmp/disk" -nobrowse -quiet
pkill -x DeskGlow || true
rm -rf /Applications/DeskGlow.app
ditto "$tmp/disk/DeskGlow.app" /Applications/DeskGlow.app
open /Applications/DeskGlow.app
echo "DeskGlow is installed. Look for the sun icon in the menu bar."
