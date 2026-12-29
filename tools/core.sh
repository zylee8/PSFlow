#!/usr/bin/env bash
# Cross-build pinned local sources. Nothing is installed outside build/deps.
# SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
src="$root/vendor/src"
tools="$root/tools/core"
dep="${PSFLOW_DEPS:-$root/build/deps}"
jobs="${JOBS:-4}"
case "$dep" in /*) ;; *) echo 'PSFLOW_DEPS must be absolute' >&2; exit 2;; esac
mkdir -p "$dep"
export COPYFILE_DISABLE=1
for cmd in x86_64-w64-mingw32-clang x86_64-w64-mingw32-gcc perl make cmake ninja tar patch; do
  command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 1; }
done
if command -v shasum >/dev/null; then
  (cd "$src" && shasum -a 256 -c SHA256SUMS)
else
  (cd "$src" && sha256sum -c SHA256SUMS)
fi

unpack() {
  local target="$dep/$2"
  if [ ! -f "$target/.extracted" ]; then
    mkdir -p "$target"
    tar -xzf "$src/$1.tar.gz" -C "$target" --strip-components "$3"
    touch "$target/.extracted"
  fi
}
unpack chiaki-ng-1.10.1 chiaki 0
unpack openssl-3.6.4 openssl 1
unpack opus-1.6.1 opus 1

# LAN-only build: patch copies of four sources, leaving the archives and the
# original extracted code untouched. The PSN HTTP client is excluded entirely.
mkdir -p "$dep/lan"
if [ ! -f "$dep/lan/applied.patch" ] || ! cmp -s "$tools/lan.patch" "$dep/lan/applied.patch"; then
  cp "$dep/chiaki/lib/src/"{common,ctrl,regist,session}.c "$dep/lan/"
  (cd "$dep/lan" && patch -p1 < "$tools/lan.patch")
  cp "$tools/lan.patch" "$dep/lan/applied.patch"
fi

if [ ! -f "$dep/openssl/.psflow-complete" ] || [ ! -s "$dep/openssl/libcrypto.a" ]; then
  echo 'Building OpenSSL 3.6.4 libcrypto ...'
  (
    trap 'tail -25 "$dep/ssl.log" >&3' ERR
    cd "$dep/openssl"
    ./Configure mingw64 --cross-compile-prefix=x86_64-w64-mingw32- \
        no-shared no-tests no-module no-dso no-apps no-autoload-config --prefix=C:/PSFlow
    make -j"$jobs" build_generated
    make -j"$jobs" libcrypto.a
    touch .psflow-complete
  ) 3>&2 > "$dep/ssl.log" 2>&1
fi
common_opts=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE="$tools/mingw.cmake")
echo 'Building Opus 1.6.1 ...'
cmake -S "$dep/opus" -B "$dep/opus-build" "${common_opts[@]}" \
  -DCMAKE_PROJECT_INCLUDE="$tools/prefix.cmake" -DCMAKE_INSTALL_PREFIX="$dep/local" \
  -DBUILD_SHARED_LIBS=OFF -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF
cmake --build "$dep/opus-build" -j "$jobs"
cmake --install "$dep/opus-build"
echo 'Building LAN chiaki-ng 1.10.1 ...'
cmake -S "$tools" -B "$dep/core-build" "${common_opts[@]}" \
  -DDEPS="$dep" -DGEN="$root/vendor/generated"
cmake --build "$dep/core-build" -j "$jobs"

# Pull in the same static archive members as the player and verify the link.
# This console EXE is an optional offline test for a Windows computer.
x86_64-w64-mingw32-clang -static -s -Wl,--no-insert-timestamp -O2 -I"$dep/chiaki/lib/include" -I"$dep/core-build/include" \
    -I"$dep/openssl/include" -I"$dep/local/include" tools/core/smoke.c \
    "$dep/core-build/libChiakiCore.a" "$dep/local/lib/libopus.a" "$dep/openssl/libcrypto.a" \
    -lws2_32 -lbcrypt -liphlpapi -lcrypt32 -ladvapi32 -luser32 -o "$dep/core-smoke.exe"
echo 'Windows x64 core and offline probe linked. The probe was not executed.'
