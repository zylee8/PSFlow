#!/bin/bash
# Produce a portable app archive and complete corresponding source in build/dist.
set -euo pipefail
cd "$(dirname "$0")/.."
export COPYFILE_DISABLE=1
bash build.sh
out="$PWD/build/dist"
mkdir -p "$out"
stage=$(mktemp -d "$PWD/build/source.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/PSFlowMac"
cp -R .gitignore .gitattributes build.sh Info.plist LICENSE README.md GUIDE.md VERIFICATION.md docs licenses reports resources src tests tools vendor "$stage/PSFlowMac/"
find "$stage/PSFlowMac" -type f \( -name '.DS_Store' -o -name '*.pyc' -o -name '._*' \) -delete
(
    cd "$stage/PSFlowMac/vendor/src"
    shasum -a 256 -c SHA256SUMS
)
mkdir -p "$stage/mac"
ditto --norsrc build/PSFlow.app "$stage/mac/PSFlow.app"
cp resources/使用说明.html "$stage/mac/"
ditto -c -k --norsrc "$stage/mac" "$stage/PSFlow-Mac.zip"
ditto -c -k --norsrc --keepParent "$stage/PSFlowMac" "$stage/PSFlow-Source.zip"
for file in PSFlow-Mac.zip PSFlow-Source.zip; do
    unzip -tq "$stage/$file"
    mv "$stage/$file" "$out/$file"
done
(cd "$out" && shasum -a 256 PSFlow-Mac.zip PSFlow-Source.zip > SHA256SUMS)
echo "Archives available in $out"
