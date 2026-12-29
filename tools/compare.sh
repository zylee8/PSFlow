#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
command -v ffmpeg >/dev/null
command -v ffprobe >/dev/null
clang -mmacosx-version-min=15.4 -O3 -Wall -fobjc-arc -Isrc \
    -framework AppKit -framework CoreGraphics -framework CoreVideo -framework Accelerate \
    -framework Metal -framework MetalFX -framework QuartzCore -framework VideoToolbox -framework CoreMedia \
    tools/Compare.m src/{PSDemo,PSPipeline,PSMotion,PSRenderer}.m -o build/compare
temp=build/PSFlow-preview.partial.mp4
trap 'rm -f "$temp"' EXIT
build/compare | ffmpeg -hide_banner -loglevel error -y \
    -f rawvideo -pix_fmt nv12 -video_size 3840x1440 -framerate 60 -i pipe:0 \
    -an -c:v libx264 -threads 4 -preset veryfast -crf 15 -pix_fmt yuv420p \
    -color_primaries bt709 -color_trc bt709 -colorspace bt709 -color_range tv \
    -bsf:v h264_metadata=colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1 -movflags +faststart "$temp"
[[ "$(ffprobe -v error -select_streams v -show_entries stream=nb_frames -of csv=p=0 "$temp")" == 540 ]]
mv "$temp" build/PSFlow-preview.mp4
echo "Wrote build/PSFlow-preview.mp4"
