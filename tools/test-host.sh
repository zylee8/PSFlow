#!/usr/bin/env bash
# Native offline tests. No user profiles or audio/video hardware.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${TEST_DIR:-build/test-host}"
mkdir -p "$out"
flags=(-O2 -Isrc -Wall -Wextra -Wno-missing-field-initializers)
if [[ ${UBSAN:-0} = 1 ]]; then flags+=(-fsanitize=undefined -fno-sanitize-recover=undefined); fi
extra=()
if [[ $(uname) = Darwin ]]; then
    CC=${HOST_CC:-/usr/bin/clang}
    CXX=${HOST_CXX:-/usr/bin/clang++}
    sdk=$(xcrun --show-sdk-path)
    extra=(-isysroot "$sdk" -isystem "$sdk/usr/include/c++/v1")
fi
for unit in Adaptive Targets; do
    "${CC:-clang}" "${flags[@]}" -std=gnu11 "tests/$unit.c" -lm -o "$out/$unit"
    "$out/$unit"
done
for unit in timeline queue ps5_packets capture; do
    "${CXX:-clang++}" "${flags[@]}" "${extra[@]}" -std=c++17 -pthread "tests/$unit.cpp" -o "$out/$unit"
    "$out/$unit"
done
