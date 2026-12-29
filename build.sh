#!/bin/bash
# Native Apple Silicon build. No downloads and no third-party deployment tools.
set -euo pipefail
cd "$(dirname "$0")"
source tools/config.sh
export COPYFILE_DISABLE=1
app=build/PSFlow.app
res="$app/Contents/Resources"
mkdir -p build "$app/Contents/MacOS" "$res/licenses"
plutil -lint Info.plist
bash tools/icon.sh
cp Info.plist "$app/Contents/"
cp build/AppIcon.icns resources/使用说明.html "$res/"
cp licenses/*.txt "$res/licenses/"
xcrun clang "${CFLAGS[@]}" src/*.m "${LIBS[@]}" -Wl,-dead_strip -Wl,-no_adhoc_codesign -o "$app/Contents/MacOS/PSFlow"
xcrun strip -x "$app/Contents/MacOS/PSFlow"
codesign --force --sign - --timestamp=none --identifier local.psflow.lan "$app"
codesign --verify --strict --verbose=2 "$app"
otool -L "$app/Contents/MacOS/PSFlow" >build/linked-libraries.txt
if grep -Eq '/opt/homebrew|/Users/|/usr/local/|ScreenCaptureKit|@rpath' build/linked-libraries.txt; then
    echo "Unexpected library dependency in release" >&2; exit 1
fi
echo "PSFlow ready at $PWD/$app"
