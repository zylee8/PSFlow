#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/config.sh
mkdir -p build/tests build/windows
[ -f build/assets/test.h265 ] || bash tests/assets.sh
xcrun clang "${CFLAGS[@]}" -DPSFLOW_UI_TEST=1 -DPSFLOW_LOOKUP_TEST=1 src/*.m "${LIBS[@]}" -framework ScreenCaptureKit -o build/tests/Window
build/tests/Window -ApplePersistenceIgnoreState YES 2>&1 | tee build/tests/window.log
if [ -z "${PSFLOW_FIRST_RUN_TEST:-}" ]; then
    PSFLOW_FIRST_RUN_TEST=1 build/tests/Window -ApplePersistenceIgnoreState YES 2>&1 | tee build/tests/first-use.log
fi
