#!/bin/bash
# Phase 3, round 3: the real -fPIC comparison. build/src-pic is a copy of PPSSPP/ with only
# Core/CMakeLists.txt reverted (the directory-wide add_compile_options(-fPIC) back in).
set -e
source "$(dirname "$0")/../env.sh"
cd "$WORK"
v() { name=$1; shift; s=$(date +%s); env VARIANT=$name ONLY_HEADLESS=1 "$@" "$TRIMUI/build-ppsspp.sh" > build/variant-$name.log 2>&1 || { echo "FAILED $name"; tail -30 build/variant-$name.log; return 1; }; echo "$name done in $(( $(date +%s) - s ))s"; }
v pic OPT=-O3 SRC="$BUILD/src-pic"
v pic-lto OPT=-O3 LTO=1 SRC="$BUILD/src-pic"
python3 - <<'PY'
import json
for v in ['pic', 'nopic']:
    d = json.load(open(f'build/ppsspp-{v}/compile_commands.json'))
    print(v, 'Core files with -fPIC:', sum('-fPIC' in e['command'].split() for e in d if '/Core/' in e['file']))
PY
for n in pic pic-lto; do sshpass -p "$DEVICE_PW" scp -q dist/variants/$n/PPSSPPHeadless "$DEVICE":/mnt/SDCARD/bench/bin/$n; done
sshpass -p "$DEVICE_PW" ssh -o ServerAliveInterval=30 "$DEVICE" 'cd /mnt/SDCARD/Emu/PSP/ppsspp2; B=/mnt/SDCARD/bench/bin; sh bench.sh -r 4 -t 25 -b 1000000 -c /mnt/SDCARD/bench/cfg/c0-r0.ini -o /mnt/SDCARD/bench/variants3 /mnt/SDCARD/bench/sets/vcs.tsv $B/pic=pic $B/nopic=nopic $B/pic-lto=pic-lto $B/nopic-lto=nopic-lto' | tail -2
sshpass -p "$DEVICE_PW" scp -q "$DEVICE":/mnt/SDCARD/bench/variants3/results.tsv build/bench/variants3.tsv
python3 "$TRIMUI/devtools/benchcmp.py" build/bench/variants3.tsv --base pic
