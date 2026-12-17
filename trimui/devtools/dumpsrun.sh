#!/bin/bash
# dumpsrun.sh LABEL RUNS [PPSSPPHeadless options...] -- render the frametests dumps on the device RUNS times
# (devtools/dumps.sh), wait for it to finish and fetch the results to $WORK/build/dumps/.
#
# To check whether the GE8300 still needs a Draw::Bugs workaround, render the dumps with it (the reference)
# and without it, then count crashes and screenshots that differ from the reference's:
#
#   dumpsrun.sh lock 3
#   dumpsrun.sh nolock 20 --ignore-gpu-bugs=PVR_SHADER_COMPILE_RACE
#   devtools/dumpscmp.py $WORK/build/dumps --ref lock
#
# WARM=1 keeps the shader cache between runs (see dumps.sh): each dump then starts like a game with a full cache.
#
# Needs dist/PPSSPPHeadless (build-ppsspp.sh with ONLY_HEADLESS=1). When the device has another binary, this
# one, assets/ and ../frametests/dumps are copied to /mnt/SDCARD/bench/dumps, and the old results there are
# deleted. dumps.sh is started detached (setsid) and polled every 20 s until it ends: run this in the background.
set -uo pipefail
source "$(dirname "$0")/../env.sh"
[ $# -ge 2 ] || {
	sed -n '2,16p' "$0"; exit 2
}
LABEL=$1
RUNS=$2
shift 2
SSH=(sshpass -p "$DEVICE_PW" ssh -o ConnectTimeout=10 -o ServerAliveInterval=30 "$DEVICE")
REMOTE=/mnt/SDCARD/bench/dumps
OUT="$WORK/build/dumps"
BIN="$DIST/PPSSPPHeadless"
[ -f "$BIN" ] || {
	echo "no $BIN: build it with ONLY_HEADLESS=1 build-ppsspp.sh" >&2; exit 1
}
if "${SSH[@]}" "[ -f /tmp/bench.pid ] && kill -0 \$(cat /tmp/bench.pid) 2>/dev/null"; then
	echo "a bench is already running on $DEVICE" >&2
	exit 1
fi

have=$("${SSH[@]}" "sha256sum $REMOTE/PPSSPPHeadless 2>/dev/null" | cut -c1-64)
want=$(sha256sum "$BIN" | cut -c1-64)
if [ "$have" != "$want" ]; then
	STAGE=$(mktemp -d)
	cp "$BIN" "$STAGE/"
	cp -R "$DIST/assets" "$STAGE/assets"
	cp -R "$SRC_DEFAULT/frametests/dumps" "$STAGE/dumps"
	(cd "$STAGE" && find dumps -type f \( -name '*.zip' -o -name '*.ppdmp' \) | LC_ALL=C sort >list.txt)
	"${SSH[@]}" "rm -rf $REMOTE && mkdir -p $REMOTE" || exit 1
	tar -C "$STAGE" -cf - . | "${SSH[@]}" "tar -C $REMOTE -xf -" || exit 1
	echo "copied $(grep -m1 -aoE 'v[0-9]+(\.[0-9]+)+(-[a-z]+\.[0-9]+)?-[0-9]+-g[0-9a-f]+(-dirty)?' "$BIN") and $(wc -l <"$STAGE/list.txt") dumps to $REMOTE"
	rm -rf "$STAGE"
fi
"${SSH[@]}" "cat >$REMOTE/dumps.sh" <"$TRIMUI/devtools/dumps.sh" || exit 1

args=
[ $# -gt 0 ] && args=$(printf ' %q' "$@")
"${SSH[@]}" "cd $REMOTE && WARM=${WARM:-0} setsid sh dumps.sh $LABEL $RUNS$args >dumps-$LABEL.log 2>&1 </dev/null &"
echo "started dumps.sh $LABEL $RUNS$args on $DEVICE"
sleep 5
# Done when dumps.sh's pid file is gone (it removes it on exit) or its pid is dead.
misses=0
while :; do
	if state=$("${SSH[@]}" "if [ -f /tmp/bench.pid ] && kill -0 \$(cat /tmp/bench.pid) 2>/dev/null; then echo running; else echo done; fi" 2>/dev/null); then
		misses=0
		[ "$state" = "done" ] && break
	else
		misses=$((misses + 1))
		# The device unreachable for 5 minutes: give up waiting (it may have rebooted).
		[ $misses -ge 15 ] && {
			echo "lost $DEVICE" >&2; exit 1
		}
	fi
	sleep 20
done
rm -rf "$OUT"
mkdir -p "$OUT"
"${SSH[@]}" "cd $REMOTE && tar -cf - runs.tsv hashes.tsv results-all.tsv logs dumps-$LABEL.log" | tar -C "$OUT" -xf -
tail -1 "$OUT/dumps-$LABEL.log"
grep "^$LABEL	" "$OUT/runs.tsv" | tail -"$RUNS"
