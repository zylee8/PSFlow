#!/bin/bash
# Requires a visible Mac desktop. No PS5, input simulation, audio or screen capture.
set -euo pipefail
old=$(cd "${1:?Path to PSFlow 0.5.1 src}" && pwd)
cd "$(dirname "$0")/.."
test -f "$old/PSPlayer.m"
mkdir -p build/tests
out=$(mktemp -d "$PWD/build/tests/playback.XXXXXXXX")
echo "Comparison results in $out"
bash tests/native-asset.sh
bash tests/repeats.sh
bash tests/parity.sh "$old" | tee "$out/parity.log"
bash tests/benchmark.sh "$old" "$out/old"
bash tests/benchmark.sh src "$out/release"
cases=('90 0 1 30' '90 1 1 30' '90 4 1 30' '90 2 1 30' '90 3 1 30' '90 0 1 60'
       '60 0 1 30' '120 0 1 30' '60 0 1 60' '90 0 0 30' '90 1 0 30' '90 0 1 0')
for ((round=0;round<3;round++)); do
    for ((i=0;i<${#cases[@]};i++)); do
        order=(old release)
        if (( (i+round)%2 )); then order=(release old); fi
        read -r target pattern ab rate <<<"${cases[i]}"
        for tag in "${order[@]}"; do
            "$out/$tag" "$target" "$pattern" "$ab" "$rate" 5 | \
                sed "s/^/version=$tag round=$round /" | tee -a "$out/results.pairs"
        done
    done
done
python3 -B tests/Compare.py "$out/results.pairs" "$out/results.csv"
