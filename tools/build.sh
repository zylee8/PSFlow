#!/usr/bin/env bash
# Cross-build the complete portable Windows x64 application with llvm-mingw.
set -euo pipefail
cd "$(dirname "$0")/.."
export COPYFILE_DISABLE=1
D="${PSFLOW_DEPS:-$PWD/build/deps}"
out="build/player"
mkdir -p "$out" build/win64/tests
if [[ ${1:-} != --app-only ]]; then bash tools/core.sh; fi
cc=x86_64-w64-mingw32-clang
cxx=x86_64-w64-mingw32-clang++
flags=(-std=c++17 -O2 -Wall -Wextra -Wno-missing-field-initializers -DUNICODE -D_UNICODE
    -DWIN32_LEAN_AND_MEAN -DNOMINMAX -D_WIN32_WINNT=0x0A00 -ffile-prefix-map="$PWD"=.
    -I"$out" -Isrc -I"$D/chiaki/lib/include" -I"$D/core-build/include"
    -I"$D/openssl/include" -I"$D/local/include")
link=(-static -s -Wl,--no-insert-timestamp -Wl,--nxcompat -Wl,--dynamicbase)
{ echo 'static constexpr char shaderSource[]=R"HLSL('; cat src/motion.hlsl; echo ')HLSL";'; } > "$out/motion.inc"
x86_64-w64-mingw32-windres -Isrc src/psflow.rc -o "$out/psflow.res.o"
for unit in main gpu capture remote; do
    echo "Compiling $unit.cpp"
    "$cxx" "${flags[@]}" -c "src/$unit.cpp" -o "$out/$unit.o"
done
"$cxx" "${link[@]}" -municode -mwindows "$out"/{main,gpu,capture,remote,psflow.res}.o \
    "$D/core-build/libChiakiCore.a" "$D/local/lib/libopus.a" "$D/openssl/libcrypto.a" \
    -lmf -lmfplat -lmfreadwrite -lmfuuid -lwmcodecdspuuid -lole32 -luuid \
    -lxinput1_4 -ld3d11 -ld3dcompiler_47 -ldxgi -ldxguid -lgdi32 -lcomctl32 \
    -lws2_32 -lbcrypt -liphlpapi -lcrypt32 -ladvapi32 -luser32 -o build/win64/PSFlow.exe
cp "$D/core-smoke.exe" build/win64/tests/
for unit in Targets Adaptive; do
    "$cc" -O2 -Isrc "${link[@]}" "tests/$unit.c" -o "build/win64/tests/$unit.exe"
done
for unit in timeline queue capture ps5_packets; do
    "$cxx" "${flags[@]}" "${link[@]}" "tests/$unit.cpp" -lws2_32 -o "build/win64/tests/$unit.exe"
done
"$cxx" "${flags[@]}" "${link[@]}" tests/decoder.cpp \
    -lmfplat -lmfuuid -lwmcodecdspuuid -lole32 -lws2_32 -o build/win64/tests/decoder.exe
cp tests/check.cmd build/win64/
cp -R licenses build/win64/
cp QUICKSTART.txt build/win64/
echo "Linked build/win64/PSFlow.exe and Windows tests. No Windows execution."
