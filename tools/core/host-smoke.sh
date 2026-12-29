#!/usr/bin/env bash
# Optional macOS-only offline check after tools/core.sh. This is not Windows execution.
# Uses existing local native development libraries. No package manager actions.
# SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
set -euo pipefail
cd "$(dirname "$0")/../.."
dep="${PSFLOW_DEPS:-$PWD/build/deps}"
native="$dep/host"
openssl="${OPENSSL_ROOT:-/opt/homebrew/opt/openssl@3}"
opus="${OPUS_ROOT:-/opt/homebrew/opt/opus}"
[ -f "$dep/lan/applied.patch" ] || { echo "Run bash tools/core.sh first" >&2; exit 1; }
mkdir -p "$native"
cmake -G Ninja -S tools/core -B "$native" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=/usr/bin/clang -DDEPS="$dep" -DGEN="$PWD/vendor/generated" \
  -DOPENSSL_INC="$openssl/include" -DOPUS_INC="$opus/include"
cmake --build "$native" -j "${JOBS:-4}"
/usr/bin/clang -O2 -I"$dep/chiaki/lib/include" -I"$native/include" \
    -I"$openssl/include" -I"$opus/include" tools/core/smoke.c \
    "$native/libChiakiCore.a" -L"$opus/lib" -L"$openssl/lib" -lopus -lcrypto \
    -framework CoreServices -o "$native/core-smoke"
"$native/core-smoke"
