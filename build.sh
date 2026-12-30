#!/bin/bash
# Builds DeskGlow.app on an Apple Silicon Mac. Needs Apple's command line tools: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"
[ "$(uname)" = Darwin ] || { echo "This has to run on a Mac."; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Run this first, then try again: xcode-select --install"; exit 1; }
target=arm64-apple-macos14.2
sdk=$(xcrun --show-sdk-path)
rm -rf build && mkdir -p build/DeskGlow.app/Contents/MacOS
xcrun clang -c -fobjc-arc -O2 -target $target -isysroot "$sdk" Bridge/Bridge.m -o build/Bridge.o
xcrun swiftc -swift-version 5 -O -parse-as-library -target $target -sdk "$sdk" -import-objc-header Bridge/Bridge.h \
  Core/*.swift App/*.swift build/Bridge.o -o build/DeskGlow.app/Contents/MacOS/DeskGlow \
  -framework Cocoa -framework SwiftUI -framework IOKit -framework ColorSync -framework CoreAudio -framework Carbon \
  -framework ScreenCaptureKit -framework CoreImage -framework Metal -framework QuartzCore -framework ServiceManagement
cp Info.plist build/DeskGlow.app/Contents/Info.plist
codesign --force --sign - build/DeskGlow.app
# Disk image with the usual drag-to-Applications layout
mkdir build/dmg
cp -R build/DeskGlow.app build/dmg/
ln -s /Applications build/dmg/Applications
hdiutil create -volname DeskGlow -srcfolder build/dmg -format UDZO -ov build/DeskGlow.dmg >/dev/null
rm -rf build/dmg
echo "Done: $(pwd)/build/DeskGlow.dmg"
[ -n "${CI:-}" ] || open build/DeskGlow.dmg
