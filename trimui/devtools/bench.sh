#!/bin/sh
# bench.sh -- benchmark one or more builds of the real frontend (PPSSPPSDL_TrimUI) on the device.
#
# Each run starts the frontend fullscreen on a savestate, at normal speed (FIFO, the game's own frame
# pacing, presenting to the panel), records --profile-log, and stops it after a fixed wall time. Speed is
# the emulated time the frame profiler counted (vblanks x 1001/60000 s) over the wall time, from SKIP
# seconds after the game starts running (the first frame with vblanks, after the state load and the shader
# cache's pipelines; SKIP covers the first JIT and pipeline compiles): 1.00 = full speed, lower is
# slower than a PSP. It can't exceed about 1.00, so headroom shows as frame times instead (p50/p95).
# (Headless was dropped: its offscreen presents and missing pacing didn't match what the player sees.)
#
#   bench.sh [options] SETFILE BIN[=LABEL[@INI]] [BIN[=LABEL[@INI]]...]
#   bench.sh stop          stop a running bench (and everything it started), resume spruce's menu
#
#   @INI gives that entry its own config instead of -c (to compare settings with the same binary).
#   -e LABEL=VAR=VALUE  set an environment variable for that label's runs only (repeatable), e.g.
#               -e nowait=PPSSPP_NO_PRESENT_WAIT=1
#
#   -r N        rounds (default 3); the builds alternate within each round, so drift hits them evenly
#   -t SECS     wall seconds measured per run, after the skip (default 25)
#   -s SECS     wall seconds skipped after the game starts running (default 12)
#   -c INI      config for the run (default: the live ppsspp.ini), appended with --appendconfig
#   -g BACKEND  --graphics= backend (default vulkan); the configs' GraphicsBackend has to match it
#   -k KHZ      CPU clock (default 1800000); all four cores are brought online
#   -b KB       hold a ballast so the system has KB of MemTotal (1 GB retail: 1000000); 0 = none
#   -m KB       min_free_kbytes while the ballast is held (default 3456)
#   -o DIR      results directory (default /mnt/SDCARD/bench/<date>)
#   -a "ARGS"   extra frontend arguments for every run (--cpu-mhz=0, --enable-config-bool=...)
#   -w MC       before each run, wait until the CPU is below MC millidegrees (e.g. 60000; default off),
#               so every run starts from the same temperature
#
# SETFILE has one game per line: NAME<TAB>ISO<TAB>STATE[<TAB>ARGS] ('#' comments). ARGS are extra
# frontend arguments for that game. Runs use HOME=/mnt/SDCARD/bench/home (mkstate.sh's), not the
# player's config. Each run writes a line to DIR/results.tsv (header below), and its log and
# profile to DIR/logs/. Summarize with benchcmp.py on the host.
#
# Columns: label game round emu_s wall_s fps user_s sys_s maxrss_kb memavail_min_kb pswpin pswpout
#          temp_max_mc freq_min_khz online_ok gpu_avg ms_p95 rc
# (emu_s / wall_s is the speed, fps the host frames per second, ms_p95 the 95th percentile frame time.)
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
PIDFILE=/tmp/bench.pid
if [ "${1:-}" = stop ]; then
	# The run's processes are in their own process group (see below); TERM to the group stops the
	# emulator mid-run too, and the leader's trap then resumes the menu and frees the ballast.
	[ -f "$PIDFILE" ] || {
		echo "no bench running"; exit 0
	}
	P=$(cat "$PIDFILE")
	kill -TERM -"$P" 2>/dev/null || kill -TERM "$P" 2>/dev/null
	i=0
	while kill -0 "$P" 2>/dev/null && [ $i -lt 20 ]; do
		sleep 0.5
		i=$((i + 1))
	done
	kill -KILL -"$P" 2>/dev/null
	rm -f "$PIDFILE"
	for p in $(pgrep -f 'spruce/scripts/principal.sh') $(pgrep -f 'MainUI'); do kill -CONT "$p" 2>/dev/null; done
	for p in $(pgrep -f '/ballast'); do kill -TERM "$p" 2>/dev/null; done
	echo "stopped"
	exit 0
fi
# Run as the leader of a process group of our own, so "bench.sh stop" (or a TERM to the group) reaches
# the pipeline subshell and the emulator as well as this shell.
if [ "${BENCH_PGRP:-}" != 1 ]; then
	BENCH_PGRP=1 exec setsid sh "$0" "$@"
fi
echo $$ >"$PIDFILE"
ROUNDS=3
EMU=25
SKIP=12
INI=/mnt/SDCARD/Saves/.config/ppsspp/PSP/SYSTEM/ppsspp.ini
GFX=vulkan
KHZ=1800000
BALLAST=0
MINFREE=3456
OUT=""
EXTRA=""
COOL=0
ENVS=""
while getopts "r:t:s:c:g:k:b:m:o:a:w:e:" o; do
	case $o in
	r) ROUNDS=$OPTARG ;; t) EMU=$OPTARG ;; s) SKIP=$OPTARG ;; c) INI=$OPTARG ;; g) GFX=$OPTARG ;; k) KHZ=$OPTARG ;;
	b) BALLAST=$OPTARG ;; m) MINFREE=$OPTARG ;; o) OUT=$OPTARG ;; a) EXTRA=$OPTARG ;; w) COOL=$OPTARG ;; e) ENVS="$ENVS $OPTARG" ;;
	*)
		sed -n '2,20p' "$0"; exit 2
		;;
	esac
done
shift $((OPTIND - 1))
[ $# -ge 2 ] || {
	sed -n '2,20p' "$0"; exit 2
}
SET=$1; shift
[ -f "$SET" ] || {
	echo "no set file $SET" >&2; exit 2
}
[ -n "$OUT" ] || OUT=/mnt/SDCARD/bench/$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT/logs"
# The builds, kept apart from "$@", which the loop below reuses for word splitting. No spaces in paths.
BUILDS="$*"
export LD_LIBRARY_PATH="/usr/trimui/lib:/usr/lib:/lib:$DIR"
export HOME=/mnt/SDCARD/bench/home
# The config is copied, so the live one can change during a long run without affecting it.
cp "$INI" "$OUT/config.ini"
# --appendconfig is applied again when the game starts, so a config's GraphicsBackend wins over -g.
# Refuse a run whose configs would quietly run another backend than the one asked for.
case $GFX in vulkan) WANT=3 ;; gles* | opengl*) WANT=0 ;; *) WANT="" ;; esac
for b in $BUILDS; do
	case "$b" in (*@*) c=${b#*@} ;; (*) c="$OUT/config.ini" ;; esac
	have=$(sed -n 's/^GraphicsBackend = \([0-9]*\).*/\1/p' "$c" | head -1)
	if [ -n "$WANT" ] && [ -n "$have" ] && [ "$have" != "$WANT" ]; then
		echo "$c has GraphicsBackend = $have, which overrides -g $GFX: use a config for that backend" >&2
		rm -f "$PIDFILE"
		exit 2
	fi
done

# spruce's menu loop (principal.sh) calls set_smart on every pass, which drops the CPU to its menu
# clock with cores 1 and 2 offline, and PyUI (MainUI) polls in the background. Both are stopped
# (SIGSTOP) for the run and resumed on exit, as run.sh does for MainUI.
FROZEN=""
for p in $(pgrep -f 'spruce/scripts/principal.sh') $(pgrep -f 'MainUI'); do
	[ "$p" != $$ ] && kill -STOP "$p" 2>/dev/null && FROZEN="$FROZEN $p"
done
PINNER=""
BPID=""
SAMPLER=""
cleanup() {
	[ -n "$PINNER" ] && kill "$PINNER" 2>/dev/null
	[ -n "$SAMPLER" ] && kill "$SAMPLER" 2>/dev/null
	[ -n "$BPID" ] && kill "$BPID" 2>/dev/null && wait "$BPID" 2>/dev/null
	# shellcheck disable=SC2086
	[ -n "$FROZEN" ] && kill -CONT $FROZEN 2>/dev/null
	FROZEN=""
	rm -f "$PIDFILE"
}
# On a stop, take the whole group down: the loop runs in a pipeline subshell, and the emulator under it.
trap 'trap - TERM; cleanup; kill -TERM -$$ 2>/dev/null; exit 130' INT TERM HUP
trap cleanup EXIT

sh "$DIR/cpu.sh" "$KHZ" >/dev/null || exit 1
# Re-pin every 2 s anyway, in case something else (a watchdog, a hotkey) changes the clock or cores.
(while :; do
	sleep 2
	sh "$DIR/cpu.sh" "$KHZ" >/dev/null 2>&1
done) &
PINNER=$!

if [ "$BALLAST" != 0 ]; then
	rm -f /tmp/ballast.pid
	"$DIR/ballast" -t "$BALLAST" -m "$MINFREE" -p /tmp/ballast.pid >"$OUT/ballast.txt" 2>&1 &
	BPID=$!
	i=0
	while [ ! -f /tmp/ballast.pid ] && [ $i -lt 120 ]; do
		sleep 1
		i=$((i + 1))
	done
	[ -f /tmp/ballast.pid ] || {
		echo "ballast failed:"
		cat "$OUT/ballast.txt"; exit 1
	}
	cat "$OUT/ballast.txt"
fi

{
	echo "# frontend $(date) khz=$KHZ gfx=$GFX wall=$EMU skip=$SKIP rounds=$ROUNDS env=$ENVS ballast=$BALLAST cool=$COOL extra=$EXTRA"
	echo "# kernel $(uname -v) fw $(cat /etc/version 2>/dev/null)"
	echo "# $(grep -E 'MemTotal|MemAvailable' /proc/meminfo | tr -s ' ' | tr '\n' ' ')"
	for b in $BUILDS; do echo "# build ${b#*=}: $(md5sum "${b%%=*}" | cut -c1-12) $(ls -l "${b%%=*}" | awk '{print $5}')"; done
	for b in $BUILDS; do case "$b" in (*@*) echo "# config ${b#*@}: $(grep -E '^(CPUSpeed|SkipGPUReadbackMode|InflightFrames|AnisotropyLevel|MultiThreading|SeparateSASThread|SASMixingThread|GraphicsBackend) ' "${b#*@}" | tr -s ' ' | tr '\n' ';')" ;; esac; done
	printf 'label\tgame\tround\temu_s\twall_s\tfps\tuser_s\tsys_s\tmaxrss_kb\tmemavail_min_kb\tpswpin\tpswpout\ttemp_max_mc\tfreq_min_khz\tonline_ok\tgpu_avg\tms_p95\trc\n'
} >"$OUT/results.tsv"

sample() { # one line every 0.5 s: memavail temp freq online gpu3d geom
	while :; do
		ma=$(awk '/^MemAvailable/{print $2}' /proc/meminfo)
		tp=$(cat /sys/class/thermal/thermal_zone0/temp)
		fq=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)
		on=$(cat /sys/devices/system/cpu/online)
		# The DDK reports only the total; its GEOM / 3D lines stay at 0%. Column 6 is kept as the 3D one.
		g=$(awk '/^GPU +Utilisation/{gt=$3} /^3D +Utilisation/{g3=$3} END{gsub("%","",gt); gsub("%","",g3); print gt+0, g3+0}' /sys/kernel/debug/pvr/status 2>/dev/null)
		echo "$ma $tp $fq $on $g"
		sleep 0.5
	done
}
vmstat_swap() { awk '/^pswpin/{i=$2} /^pswpout/{o=$2} END{print i, o}' /proc/vmstat; }

r=1
while [ $r -le "$ROUNDS" ]; do
	grep -v '^#' "$SET" | grep -v '^[[:space:]]*$' | while IFS="$(printf '\t')" read -r NAME ISO STATE GARGS; do
		for b in $BUILDS; do
			BIN=${b%%=*}
			LABEL=${b#*=}
			[ "$LABEL" = "$b" ] && LABEL=$(basename "$BIN")
			CFG="$OUT/config.ini"
			case "$LABEL" in (*@*)
				CFG=${LABEL#*@}
				LABEL=${LABEL%%@*}
				;;
			esac
			LOG="$OUT/logs/$LABEL.$NAME.$r"
			rm -f "$LOG.prof"
			if [ "$COOL" != 0 ]; then
				i=0
				while [ "$(cat /sys/class/thermal/thermal_zone0/temp)" -ge "$COOL" ] && [ $i -lt 300 ]; do
					sleep 2
					i=$((i + 1))
				done
			fi
			# No drop_caches: cold, the frontend spent over 30 s re-reading itself, its assets and fonts
			# from the SD card. Warm caches are what a player has after the first launch anyway.
			set -- $(vmstat_swap)
			SI0=$1
			SO0=$2
			sample >"$LOG.samples" &
			SAMPLER=$!
			# shellcheck disable=SC2086
			RUNENV=""
			for e in $ENVS; do [ "${e%%=*}" = "$LABEL" ] && RUNENV="$RUNENV ${e#*=}"; done
			# shellcheck disable=SC2086
			(cd "$(dirname "$BIN")" && exec env $RUNENV busybox time -f "TIME %e %U %S %M" "$BIN" "$ISO" --fullscreen \
				--graphics="$GFX" --appendconfig="$CFG" --state="$STATE" --profile-log="$LOG.prof" \
				$EXTRA $GARGS </dev/null >"$LOG.out" 2>"$LOG.err") &
			RUNNER=$!
			# Wait for the game: the profile log's first frame with vblanks, up to 90 s. Frames before it are
			# the state load and the shader cache's pipelines, which take longer on some builds (PowerVR
			# compiles one pipeline at a time since 2.0.1) and would otherwise count as slow emulation.
			i=0
			while ! grep -q '"vblank":\[' "$LOG.prof" 2>/dev/null && kill -0 $RUNNER 2>/dev/null && [ $i -lt 180 ]; do
				sleep 0.5
				i=$((i + 1))
			done
			# The samples taken so far: the measured window's samples start SKIP s after these.
			S0=$(wc -l <"$LOG.samples")
			# SKIP and the measured window run from that frame. The log's t counts from the profiler's
			# start, a little before it, so the awk below measures [first + SKIP, first + SKIP + EMU] by t.
			sleep $((SKIP + EMU + 2))
			# The frontend has no timeout. Stop it with SIGTERM (not spruce's SIGUSR1, which would save):
			# it's busybox time's only child, so find it by parent PID rather than by name.
			EMUPID=$(awk -v pp=$RUNNER '$1 == "PPid:" && $2 == pp { split(FILENAME, a, "/"); print a[3] }' /proc/[0-9]*/status 2>/dev/null | head -1)
			[ -n "$EMUPID" ] && kill -TERM "$EMUPID" 2>/dev/null
			i=0
			while kill -0 $RUNNER 2>/dev/null && [ $i -lt 20 ]; do
				sleep 0.5
				i=$((i + 1))
			done
			[ -n "$EMUPID" ] && kill -KILL "$EMUPID" 2>/dev/null
			wait $RUNNER 2>/dev/null
			# Ended by us: 0. A crash before the end shows as an early last frame (see below).
			RC=0
			kill $SAMPLER 2>/dev/null
			wait $SAMPLER 2>/dev/null
			SAMPLER=""
			set -- $(vmstat_swap)
			SI=$(($1 - SI0))
			SO=$(($2 - SO0))
			# From the profile log: frames after SKIP s, their vblanks (emulated time) and wall time.
			# emu_s wall_s fps p95, or NA if the game crashed or never got going.
			set -- $(awk -v skip="$SKIP" -v want="$EMU" '
				/^\{"f"/ {
					t = $0; sub(/.*"t":/, "", t); sub(/,.*/, "", t); t += 0
					v = 0
					if (match($0, /"vblank":\[[0-9.]+,[0-9]+\]/)) { x = substr($0, RSTART, RLENGTH); sub(/.*,/, "", x); v = x + 0 }
					if (first == "") { if (v == 0) next; first = t }
					if (t < first + skip || t > first + skip + want) next
					ms = $0; sub(/.*"ms":/, "", ms); ms += 0
					if (n == 0) t0 = t
					t1 = t; vb += v; fms[n++] = ms
				}
				END {
					w = t1 - t0
					if (n < 10 || w < want * 0.8) { print "NA NA NA NA"; exit }
					# p95 of the frame times: sort a copy (busybox awk has no asort).
					for (i = 0; i < n; i++) for (j = i + 1; j < n; j++) if (fms[j] < fms[i]) { x = fms[i]; fms[i] = fms[j]; fms[j] = x }
					printf "%.3f %.3f %.2f %.1f\n", vb * 1001 / 60000, w, n / w, fms[int(n * 0.95)]
				}' "$LOG.prof" 2>/dev/null)
			EMUS=${1:-NA}
			WALL=${2:-NA}
			FPS=${3:-NA}
			P95=${4:-NA}
			set -- $(grep -h '^TIME' "$LOG.err" | tail -1)
			US=${3:-NA}
			SY=${4:-NA}
			RSS=${5:-NA}
			# The samples of the measured window only (2 per second, SKIP s after the game started).
			STATS=$(awk -v from=$((S0 + SKIP * 2)) '
				NR <= from { next }
				{ if (n == 0 || $1 < ma) ma = $1; if ($2 > tp) tp = $2; if (n == 0 || $3 < fq) fq = $3
				  if ($4 != "0-3") bad = 1; g3 += $5; n++ }
				END { if (n == 0) { print "NA NA NA NA NA"; exit }
				      printf "%d %d %d %d %.1f\n", ma, tp, fq, bad ? 0 : 1, g3 / n }' "$LOG.samples")
			set -- $STATS
			printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
				"$LABEL" "$NAME" "$r" "${EMUS:-NA}" "${WALL:-NA}" "$FPS" "$US" "$SY" "$RSS" "$1" "$SI" "$SO" \
				"$2" "$3" "$4" "$5" "$P95" "$RC" | tee -a "$OUT/results.tsv"
		done
	done
	r=$((r + 1))
done
echo "results: $OUT/results.tsv"
