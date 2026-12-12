#!/bin/bash
# Phase 3, round 2: the -fPIC scoping fix (Core/CMakeLists.txt), alone and with LTO.
set -e
source "$(dirname "$0")/../env.sh"
cd "$WORK"
v() { name=$1; shift; s=$(date +%s); env VARIANT=$name ONLY_HEADLESS=1 "$@" "$TRIMUI/build-ppsspp.sh" > build/variant-$name.log 2>&1 || { echo "FAILED $name"; tail -30 build/variant-$name.log; return 1; }; echo "$name done in $(( $(date +%s) - s ))s"; tail -2 build/variant-$name.log | head -1; }
v nopic OPT=-O3
v nopic-lto OPT=-O3 LTO=1
v o3 OPT=-O3
v lto OPT=-O3 LTO=1
for n in nopic nopic-lto o3 lto; do sshpass -p "$DEVICE_PW" scp -q dist/variants/$n/PPSSPPHeadless "$DEVICE":/mnt/SDCARD/bench/bin/$n; done
sshpass -p "$DEVICE_PW" ssh -o ServerAliveInterval=30 "$DEVICE" 'cd /mnt/SDCARD/Emu/PSP/ppsspp2; B=/mnt/SDCARD/bench/bin; sh bench.sh -r 4 -t 25 -b 1000000 -c /mnt/SDCARD/bench/cfg/c0-r0.ini -o /mnt/SDCARD/bench/variants2 /mnt/SDCARD/bench/sets/vcs.tsv $B/o3=o3 $B/nopic=nopic $B/lto=lto $B/nopic-lto=nopic-lto' | tail -3
sshpass -p "$DEVICE_PW" scp -q "$DEVICE":/mnt/SDCARD/bench/variants2/results.tsv build/bench/variants2.tsv
python3 "$TRIMUI/devtools/benchcmp.py" build/bench/variants2.tsv --base o3
