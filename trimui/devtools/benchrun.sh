#!/bin/bash
# benchrun.sh -- run bench.sh on the device from the host, wait for it to finish, fetch and compare.
#
#   benchrun.sh NAME [bench.sh options and arguments...]
#
# Starts bench.sh detached on the device (setsid, so a dropped ssh session doesn't stop it) with
# -o /mnt/SDCARD/bench/NAME, polls every 20 s until it ends, copies results.tsv to
# $WORK/build/bench/NAME.tsv and prints benchcmp.py's table (with --base set to BASE= if given).
# Exits non-zero if the run didn't produce any results. Run it in the background (bg_run) and it
# reports when the bench is done.
#
#   BASE=c0 benchrun.sh fe-baseline -r 3 -t 25 /mnt/SDCARD/bench/sets/set3.tsv BIN=c0@INI ...
set -euo pipefail
source "$(dirname "$0")/../env.sh"
[ $# -ge 2 ] || {
	sed -n '2,12p' "$0"; exit 2
}
NAME=$1; shift
SSH=(sshpass -p "$DEVICE_PW" ssh -o ConnectTimeout=10 -o ServerAliveInterval=30 "$DEVICE")
REMOTE=/mnt/SDCARD/bench/$NAME
APP=/mnt/SDCARD/Emu/PSP/ppsspp2

# Refuse to start over a running bench.
if "${SSH[@]}" "[ -f /tmp/bench.pid ] && kill -0 \$(cat /tmp/bench.pid) 2>/dev/null"; then
	echo "a bench is already running on $DEVICE (sh $APP/bench.sh stop to end it)" >&2
	exit 1
fi
args=$(printf ' %q' "$@")
"${SSH[@]}" "cd $APP && setsid sh bench.sh -o $REMOTE$args > /tmp/$NAME.log 2>&1 < /dev/null &"
echo "started $NAME on $DEVICE"
sleep 5
# Done when bench.sh's pid file is gone (it removes it on exit, stop or interrupt) or its pid is dead.
misses=0
while :; do
	if state=$("${SSH[@]}" "if [ -f /tmp/bench.pid ] && kill -0 \$(cat /tmp/bench.pid) 2>/dev/null; then echo running; else echo done; fi" 2>/dev/null); then
		misses=0
		[ "$state" = done ] && break
	else
		misses=$((misses + 1))
		# The device unreachable for 5 minutes: give up waiting (it may have rebooted).
		[ $misses -ge 15 ] && {
			echo "device unreachable, stopped waiting" >&2; exit 1
		}
	fi
	sleep 20
done
"${SSH[@]}" "tail -3 /tmp/$NAME.log" || true
mkdir -p "$BUILD/bench"
sshpass -p "$DEVICE_PW" scp -q "$DEVICE:$REMOTE/results.tsv" "$BUILD/bench/$NAME.tsv"
rows=$(grep -vc '^#\|^label' "$BUILD/bench/$NAME.tsv" || true)
echo "$rows runs -> $BUILD/bench/$NAME.tsv"
[ "$rows" -gt 0 ] || exit 1
python3 "$TRIMUI/devtools/benchcmp.py" "$BUILD/bench/$NAME.tsv" ${BASE:+--base "$BASE"}
