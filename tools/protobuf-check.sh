#!/bin/bash
# Optional provenance check for generated files. Leaves vendor/ intact.
set -euo pipefail
cd "$(dirname "$0")/.."
dep="$PWD/build/deps/chiaki"
test -e "$dep/lib/protobuf/takion.proto" || { echo 'Run tools/third-party.sh first.' >&2; exit 1; }
dest="$PWD/build/proto-verify"; mkdir -p "$dest"
(
    cd "$dest"
    python3 -m grpc_tools.protoc -I "$dep/lib/protobuf" --descriptor_set_out=takion.pb takion.proto
    python3 "$dep/third-party/nanopb/generator/nanopb_generator.py" takion.pb
)
for f in takion.pb takion.pb.h takion.pb.c; do cmp "$dest/$f" "vendor/generated/$f"; done
echo 'Verified generated nanopb bindings.'
