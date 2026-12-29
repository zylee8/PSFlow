#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/assets
command -v ffmpeg >/dev/null || { echo "Requires FFmpeg with libx264 and libx265 to generate local test samples." >&2; exit 1; }
for n in 264 265; do
    fmt=h264
    if [ "$n" = "265" ]; then fmt=hevc; fi
    ffmpeg -loglevel error -y -f lavfi -i testsrc2=size=1920x1080:rate=30 \
        -frames:v 36 -pix_fmt yuv420p -vcodec "libx$n" -tune zerolatency \
        -preset ultrafast -threads 3 "-x$n-params" 'aud=1:repeat-headers=1:log-level=error:keyint=15:bframes=0' \
        -bf 0 -f "$fmt" "build/assets/test.h$n"
    ffmpeg -loglevel error -y -f lavfi -i testsrc2=size=1280x720:rate=60 \
        -frames:v 60 -pix_fmt yuv420p -vcodec "libx$n" -tune zerolatency \
        -preset ultrafast -threads 3 "-x$n-params" 'aud=1:repeat-headers=1:log-level=error:keyint=20:bframes=0' \
        -bf 0 -f "$fmt" "build/assets/small.h$n"
done
