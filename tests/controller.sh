#!/bin/bash
# Isolated software-input feasibility check. No paired device is opened.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/config.sh
mkdir -p build/tests
xcrun clang "${CFLAGS[@]}" tests/ControllerInput.m "${LIBS[@]}" -o build/tests/ControllerInput
build/tests/ControllerInput | tee build/tests/ControllerInput.log
