#!/bin/sh
# dumps.sh LABEL RUNS [PPSSPPHeadless options...] -- on the device: render the frametests dumps with
# PPSSPPHeadless on Vulkan, RUNS times. dumpsrun.sh copies this, the binary, assets/ and the dumps to
# /mnt/SDCARD/bench/dumps, starts it there and fetches the results.
#
# Each run is a fresh process with no shader cache, so every pipeline is compiled again. Appends one line
# per run to runs.tsv (label, run, exit code, dumps finished, seconds, temperature in m°C), one per
# screenshot to hashes.tsv (label, run, md5, file) and headless's --results lines to results-all.tsv.
# Logs (--log, which includes each pipeline's compile time): logs/LABEL.N.log.gz. Run numbers continue
# from earlier calls with the same label.
#
# WARM=1 keeps the shader cache (memstick/PSP/SYSTEM/CACHE) between runs, so each dump starts by creating its
# game's cached pipelines all at once, as the frontend does when a game starts. A run with an empty cache fills it.
#
# For the whole call, spruce's menu is closed (as bench.sh does) and the CPU is pinned like spruce's
# Performance mode: four cores at 1.8 GHz.
DIR=$(cd "$(dirname "$0")" && pwd)
cd "$DIR" || exit 1
LABEL=${1:?usage: dumps.sh LABEL RUNS [PPSSPPHeadless options...]}
RUNS=${2:?usage: dumps.sh LABEL RUNS [PPSSPPHeadless options...]}
shift 2
CPU=/mnt/SDCARD/Emu/PSP/ppsspp2/cpu.sh
MENUSH=/mnt/SDCARD/Emu/PSP/ppsspp2/menu.sh
PIDFILE=/tmp/bench.pid
if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
	echo "a bench is running (pid $(cat "$PIDFILE"))" >&2
	exit 2
fi
echo $$ >"$PIDFILE"
MENU=$(sh "$MENUSH" close)
PINNER=
cleanup() {
	[ -n "$PINNER" ] && kill "$PINNER" 2>/dev/null
	[ "$MENU" = closed ] && sh "$MENUSH" open
	sh "$CPU" restore >/dev/null 2>&1
	rm -f "$PIDFILE"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
sh "$CPU" 1800000
# Re-pin every 2 s anyway, in case something else (a watchdog, a hotkey) changes the clock or cores.
(while :; do sleep 2; sh "$CPU" 1800000 >/dev/null 2>&1; done) &
PINNER=$!

mkdir -p logs shots
i=$(grep -c "^$LABEL	" runs.tsv 2>/dev/null)
i=${i:-0}
end=$((i + RUNS))
while [ "$i" -lt "$end" ]; do
	i=$((i + 1))
	out=shots/$LABEL/$i
	rm -rf "$out" results.txt
	mkdir -p "$out" memstick
	cache=
	if [ "${WARM:-0}" != 1 ]; then
		rm -rf memstick/PSP/SYSTEM/CACHE
		cache=--shader-cache=false
	fi
	t0=$(date +%s)
	./PPSSPPHeadless --graphics=vulkan --dump-compat ${cache:+"$cache"} --memstick="$DIR/memstick" --log \
		--timeout-wall=60 --screenshot-dir="$out" --results=results.txt "$@" @list.txt >"logs/$LABEL.$i.log" 2>&1
	rc=$?
	t1=$(date +%s)
	fin=0
	[ -f results.txt ] && fin=$(wc -l <results.txt)
	echo "$LABEL	$i	$rc	$fin	$((t1 - t0))	$(cat /sys/class/thermal/thermal_zone0/temp)" >>runs.tsv
	(cd "$out" && find . -name '*.png' -exec md5sum {} \;) | sed "s|^|$LABEL	$i	|" >>hashes.tsv
	[ -f results.txt ] && sed "s|^|$LABEL	$i	|" results.txt >>results-all.tsv
	gzip -f "logs/$LABEL.$i.log"
done
echo "dumps.sh $LABEL: done, $(grep -c "^$LABEL	" runs.tsv) runs in runs.tsv"
