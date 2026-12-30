# DeskGlow

A menu bar app for controlling monitors on an Apple Silicon Mac. Needs macOS 14.2 or later; Liquid Glass needs macOS 26.

Each build is compiled, installed from the DMG and launched on GitHub's Macs. Commands to a real monitor, HDR, sharper text and sound have not been tested there.

## Install

Mac, in Terminal:

    curl -fsSL https://raw.githubusercontent.com/EpilogueChd/DeskGlow/main/install-mac.sh | bash

Or download `DeskGlow.dmg` (Mac) or `DeskGlow-Windows.zip` (Windows 10 and 11) from Releases. The apps are not signed with a paid certificate, so a downloaded copy shows a warning the first time.

## Build for Mac

1. In Terminal: `xcode-select --install`
2. In this folder: `bash build.sh`
3. A DeskGlow window opens (`build/DeskGlow.dmg`). Drag DeskGlow onto Applications, then open it.

Each rebuild is a new app to macOS, so Accessibility and Screen Recording permissions may need granting again.

## If something goes wrong

- Screen too dark: Control-Option-0 resets color and dimming.
- Resolution, HDR and sharper text undo themselves after 15 seconds unless you choose Keep.
- Quitting restores colors, disconnected displays and mirroring.

## Not included

- EDID overrides: a bad one can blank the only screen.
- RGB/YCbCr color modes and color range: no dependable way to set them was found.
- Color tables (.cube) and sharpening apply to Picture in Picture, not the whole desktop.
- Sharper text and virtual screens are not turned back on after a restart.
- TV and receiver control, MacBook features, and Control Center, Live Activity and AI-client integrations.
