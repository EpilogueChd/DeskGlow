#!/bin/bash
# Installs the latest DeskGlow from this private repository. Needs GitHub's gh tool, signed in.
set -e
gh release download v1.0 -R EpilogueChd/DeskGlow -p DeskGlow.dmg -O /tmp/DeskGlow.dmg --clobber
hdiutil attach /tmp/DeskGlow.dmg -mountpoint /tmp/DeskGlowDisk -nobrowse -quiet
ditto /tmp/DeskGlowDisk/DeskGlow.app /Applications/DeskGlow.app
hdiutil detach /tmp/DeskGlowDisk -quiet
open /Applications/DeskGlow.app
