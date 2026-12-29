#!/bin/bash
# Real-time, local-only long test of one unchanged decoder and player.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/config.sh
CFLAGS+=(-DPSFLOW_VISUAL_AUDIT=1)
mkdir -p build/tests
test -s build/assets/native.h265 || bash tests/native-asset.sh
test -s build/assets/hold-30.h265 || bash tests/repeats.sh
xcrun clang -Itests "${CFLAGS[@]}" tests/Soak.m src/{PSConsole,PSPlayer,PSDecoder,PSPipeline,PSRenderer,PSDemo,PSMotion}.m \
  "${LIBS[@]}" -o build/tests/Soak
build/tests/Soak "${1:-120}"
