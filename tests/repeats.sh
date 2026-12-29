#!/bin/bash
# Generate controlled 60-Hz transport with 20/24/30 unique pictures per
# second plus a static picture with small temporal compression noise.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/assets
for rate in 0 20 24 30; do
    source="testsrc2=size=1920x1080:rate=$rate"
    filter="fps=60"
    if [[ "$rate" == 0 ]]; then
        source="testsrc2=size=1920x1080:rate=60"
        filter="loop=loop=-1:size=1:start=0,setpts=N/60/TB,noise=alls=2:allf=t"
    fi
    ffmpeg -loglevel error -y -f lavfi -i "$source" -vf "$filter" \
        -frames:v 120 -pix_fmt yuv420p -vcodec libx265 -tune zerolatency -preset ultrafast \
        -threads 3 -x265-params 'pools=3:aud=1:repeat-headers=1:log-level=error:keyint=60:bframes=0' \
        -b:v 15M -maxrate 15M -bufsize 1M -bf 0 -f hevc "build/assets/hold-$rate.h265"
done
