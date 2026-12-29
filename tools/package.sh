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
# Write the standard UTF-8 flag on Chinese names. Some ZIP readers assume
# CP437 when the bit is missing, including in an app's signed Resources.
python3 - "$stage" <<'PYTHON'
import sys, zipfile
from pathlib import Path
stage=Path(sys.argv[1])
for folder,name,keep in [('mac','PSFlow-Mac.zip',False),('PSFlowMac','PSFlow-Source.zip',True)]:
    root=stage/folder
    base=stage if keep else root
    paths=sorted(p for p in root.rglob('*') if p.is_file())
    with zipfile.ZipFile(stage/name,'w',compression=zipfile.ZIP_DEFLATED) as out:
        for p in paths:
            if p.is_symlink():
                raise ValueError('Unexpected symbolic link in package')
            out.write(p, p.relative_to(base).as_posix())
    with zipfile.ZipFile(stage/name) as archive:
        if sorted(archive.namelist())!=[p.relative_to(base).as_posix() for p in paths]:
            raise ValueError('A filename changed during packaging')
PYTHON
for file in PSFlow-Mac.zip PSFlow-Source.zip; do
    unzip -tq "$stage/$file"
    mv "$stage/$file" "$out/$file"
done
(cd "$out" && shasum -a 256 PSFlow-Mac.zip PSFlow-Source.zip > SHA256SUMS)
echo "Archives available in $out"
