#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/assets
ffmpeg -loglevel error -y -f lavfi -i testsrc2=size=1920x1080:rate=60 \
    -frames:v 120 -pix_fmt yuv420p -vcodec libx265 -tune zerolatency -preset ultrafast \
    -threads 3 -x265-params 'pools=3:aud=1:repeat-headers=1:log-level=error:keyint=60:bframes=0' \
    -b:v 15M -maxrate 15M -bufsize 1M -bf 0 -f hevc build/assets/native.h265
