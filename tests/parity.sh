#!/bin/bash
# Compare visible NV12 bytes at identical interpolation phases against 0.5.1.
set -euo pipefail
old=$(cd "${1:?Path to PSFlow 0.5.1 src}" && pwd)
cd "$(dirname "$0")/.."
source tools/config.sh
test -f "$old/PSMotion.m"
mkdir -p build/tests
test -s build/assets/native.h265 || bash tests/native-asset.sh
test -s build/assets/hold-30.h265 || bash tests/repeats.sh
xcrun clang -I"$old" "${CFLAGS[@]}" -DPSMotion=PSReferenceMotion -c "$old/PSMotion.m" -o build/tests/reference.o
xcrun clang -Itests "${CFLAGS[@]}" tests/MotionParity.m build/tests/reference.o src/{PSDecoder,PSDemo,PSMotion}.m \
    "${LIBS[@]}" -o build/tests/MotionParity
build/tests/MotionParity
