#!/bin/bash
# Compile a disposable instrumented test binary. The app and source are unchanged.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/config.sh
CFLAGS+=(-DPSFLOW_VISUAL_AUDIT=1)
src=${1:-src}
out=${2:-build/tests/PlaybackBench}
mkdir -p build/tests "$(dirname "$out")"
tmp=$(mktemp -d "$PWD/build/tests/compare.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
grep -q 'PSVisOutcome result=PSPresentVisual' "$src/PSPresent.inc"
grep -q 'id<MTLCommandBuffer> cb=' "$src/PSMotion.m"
sed '/PSVisOutcome result=PSPresentVisual/a\
            extern void PSObserveMetal(double,bool,bool,double); PSObserveMetal(ts,real,result==PSVisChanged,arrival);
' "$src/PSPresent.inc" >"$tmp/PSPresent.inc"
sed '/id<MTLCommandBuffer> cb=/a\
    extern void PSDelayMotion(id<MTLCommandBuffer>); PSDelayMotion(cb);
' "$src/PSMotion.m" >"$tmp/PSMotion.m"
cp "$src/PSPlayer.m" "$tmp/"
if grep -q 'PSPlaybackDetail detail' "$src/PSPlayer.h"; then CFLAGS+=(-DPSFLOW_DETAIL=1); fi
xcrun clang -I"$src" -Itests "${CFLAGS[@]}" tests/PlaybackBench.m "$tmp"/{PSMotion,PSPlayer}.m \
    "$src"/{PSConsole,PSDecoder,PSPipeline,PSRenderer,PSDemo}.m "${LIBS[@]}" -o "$out"
