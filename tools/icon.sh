#!/bin/bash
# Run from the project root with bash tools/icon.sh. No external dependencies.
set -eu
cd "$(dirname "$0")/.."
setdir=build/icon.iconset
mkdir -p "$setdir" build/icon-tmp
export TMPDIR="$PWD/build/icon-tmp"
xcrun clang -fobjc-arc -O2 -Wall -Wextra -framework AppKit -framework ImageIO \
    -framework CoreGraphics tools/icon.m -o build/icon-render
build/icon-render "$setdir"
iconutil -c icns "$setdir" -o build/AppIcon.icns
