#!/usr/bin/env bash
# Optional offline syntax and entry-point check. Windows still uses D3DCompile.
set -eu
cd "$(dirname "$0")/.."
out="${1:-build/shader-check}"
mkdir -p "$out"
for entry in quad pairLuma shrink packRows estimate original warp; do
    stage=frag
    if [[ $entry == quad ]]; then stage=vert; fi
    "${GLSLANG:-glslangValidator}" -D -V -S "$stage" -e "$entry" --auto-map-bindings \
        src/motion.hlsl -o "$out/$entry.spv"
    test -s "$out/$entry.spv"
    echo "PASS $entry"
done
