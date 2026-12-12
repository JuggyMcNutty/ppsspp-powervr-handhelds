#!/bin/bash
# Build the Phase 3 single-variable variants, headless only, one after another.
set -e
source "$(dirname "$0")/../env.sh"
cd "$WORK"
v() { name=$1; shift; echo "=== $name $*"; s=$(date +%s); env VARIANT=$name ONLY_HEADLESS=1 "$@" "$TRIMUI/build-ppsspp.sh" > build/variant-$name.log 2>&1 || { echo "FAILED $name"; tail -30 build/variant-$name.log; return 1; }; echo "$name done in $(( $(date +%s) - s ))s"; tail -4 build/variant-$name.log; }
v o3 OPT=-O3
v o2 OPT=-O2
v nosi OPT=-O3 EXTRA_CFLAGS=-fno-semantic-interposition
v lto OPT=-O3 LTO=1
