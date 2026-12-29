#!/bin/bash
# Optional rebuild of pinned dependencies on Apple Silicon. The quick build also
# works offline without CMake by linking the included static core.
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.5
export COPYFILE_DISABLE=1
root="$PWD"; src="$root/vendor/src"; dep="$root/build/deps"; n=${JOBS:-6}
mkdir -p "$dep"
(cd "$src"; shasum -a 256 -c SHA256SUMS)
unpack() {
    if [ ! -e "$dep/$2/.extracted" ]; then
        mkdir -p "$dep/$2"
        tar -xzf "$src/$1.tar.gz" -C "$dep/$2" --strip-components "$3"
        touch "$dep/$2/.extracted"
    fi
}
unpack chiaki-ng-1.10.1 chiaki 0
unpack libevent event 1
unpack miniupnpc upnp 1
unpack json-c-0.19 json 1
unpack opus-1.6.1 opus 1
unpack openssl-3.6.4 openssl 1
if [ ! -f "$dep/openssl/libcrypto.a" ]; then
    (cd "$dep/openssl"; ./Configure darwin64-arm64-cc no-shared no-tests --prefix=/usr/local/psflow
     make -j"$n" build_libs) >build/ssl.log 2>&1 || { tail -40 build/ssl.log; exit 1; }
fi
cmake_lib() {
    local which="$1"; local folder="$2"; shift 2
    cmake -S "$dep/$folder" -B "$dep/$which-build" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_PROJECT_INCLUDE="$root/tools/core/paths.cmake" \
        -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.5 \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_INSTALL_PREFIX="$dep/local" \
        -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF "$@"
    cmake --build "$dep/$which-build" -j "$n"
    cmake --install "$dep/$which-build"
}
cmake_lib event event -DEVENT__LIBRARY_TYPE=STATIC -DEVENT__DISABLE_OPENSSL=ON -DEVENT__DISABLE_BENCHMARK=ON -DEVENT__DISABLE_TESTS=ON -DEVENT__DISABLE_REGRESS=ON -DEVENT__DISABLE_SAMPLES=ON
cmake_lib upnp upnp/miniupnpc -DUPNPC_BUILD_SHARED=OFF -DUPNPC_BUILD_TESTS=OFF -DUPNPC_BUILD_SAMPLE=OFF
cmake_lib json json -DBUILD_APPS=OFF -DDISABLE_WERROR=ON
cmake_lib opus opus -DOPUS_BUILD_TESTING=OFF -DOPUS_BUILD_PROGRAMS=OFF
cmake -S "$root/tools/core" -B "$dep/core-build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_PROJECT_INCLUDE="$root/tools/core/paths.cmake" -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET=15.5 -DDEPS="$dep" -DGEN="$root/vendor/generated"
cmake --build "$dep/core-build" -j "$n"
mkdir -p "$root/vendor/arm64/include"
cp -R "$dep/chiaki/lib/include/chiaki" "$root/vendor/arm64/include/"
cp "$dep/core-build/include/chiaki/config.h" "$root/vendor/arm64/include/chiaki/"
cp -R "$dep/openssl/include/openssl" "$root/vendor/arm64/include/"
cp -R "$dep/local/include/opus" "$root/vendor/arm64/include/"
cp "$dep/core-build/libChiakiCore.a" "$dep/local/lib/libopus.a" "$dep/local/lib/libjson-c.a" \
    "$dep/local/lib/libminiupnpc.a" "$dep/local/lib/libevent.a" "$dep/openssl/libcrypto.a" "$root/vendor/arm64/"
echo "PSFlow arm64 core built."
