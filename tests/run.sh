#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/config.sh
mkdir -p build/tests
python3 -B tests/StabilityReport.py
python3 -B tests/VisualStats.py
bash tests/controller.sh
bash tests/assets.sh
build_test() {
    local name="$1"
    shift
    xcrun clang "${CFLAGS[@]}" "tests/$name.m" "$@" "${LIBS[@]}" -o "build/tests/$name"
    "build/tests/$name" | tee "build/tests/$name.log"
}
build_test AccessUnit
build_test Start -DPSFLOW_UI_TEST=1 src/PSStart.m
build_test Recent
build_test Card src/PSCard.m src/PSAudio.m
build_test Deadline src/{PSConsole,PSPipeline,PSRenderer,PSDemo,PSMotion}.m
build_test Adaptive
build_test Visual
build_test Targets
build_test Core src/{PSPad,PSConsole,PSSelection,PSAudio,PSRemote,PSDecoder}.m
build_test AudioJitter src/PSAudio.m
build_test Lookup -DPSFLOW_LOOKUP_TEST=1 src/{PSLookup,PSConsole}.m
build_test Loopback -DPSFLOW_LOOPBACK_TEST=1 src/{PSConsole,PSAudio,PSRemote,PSDecoder}.m
build_test Decode src/{PSDecoder,PSPipeline,PSRenderer,PSMotion}.m
build_test Integration src/{PSPipeline,PSRenderer,PSDemo,PSMotion}.m
if [ "${PSFLOW_WINDOW_TEST:-0}" = "1" ]; then
    bash tests/native-asset.sh
    build_test NativePlayback -DPSFLOW_VISUAL_AUDIT=1 src/{PSConsole,PSPlayer,PSDecoder,PSPipeline,PSRenderer,PSDemo,PSMotion}.m
    bash tests/window.sh
fi
