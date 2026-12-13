#!/bin/sh
# bench.sh -- uncapped headless benchmark of one or more PPSSPPHeadless builds on the device.
#
#   bench.sh [options] SETFILE BIN[=LABEL[@INI]] [BIN[=LABEL[@INI]]...]
#   bench.sh stop          stop a running bench (and everything it started), resume spruce's menu
#
#   @INI gives that entry its own config instead of -c (to compare settings with the same binary).
#
#   -r N        rounds (default 3); the builds alternate within each round, so drift hits them evenly
#   -t SECS     emulated seconds per run, counted from the state load (default 20)
#   -c INI      config appended over headless's test defaults (default: the live ppsspp.ini)
#   -g BACKEND  --graphics= backend (default vulkan)
#   -k KHZ      CPU clock (default 1800000); all four cores are brought online
#   -b KB       hold a ballast so the system has KB of MemTotal (1 GB retail: 1000000); 0 = none
#   -m KB       min_free_kbytes while the ballast is held (default 3456)
#   -o DIR      results directory (default /mnt/SDCARD/bench/<date>)
#   -a "ARGS"   extra PPSSPPHeadless arguments for every run (--cpu-mhz=0, --enable-config-bool=...)
#   -p          also write a --profile-log per run (costs a little time)
#   -w MC       before each run, wait until the CPU is below MC millidegrees (e.g. 60000; default off),
#               so every run starts from the same temperature
#
# SETFILE has one game per line: NAME<TAB>ISO<TAB>STATE[<TAB>ARGS] ('#' comments). ARGS are extra
# PPSSPPHeadless arguments for that game, like --press=0:0x4000:60 (hold X from the load on). Each run writes a line to
# DIR/results.tsv (header below) and its stderr to DIR/logs/. Summarize with benchcmp.py on the host.
#
# Columns: label game round emu_s wall_s fps user_s sys_s maxrss_kb memavail_min_kb pswpin pswpout
#          temp_max_mc freq_min_khz online_ok gpu_avg gpu3d_avg rc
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
EMU=20
INI=/mnt/SDCARD/Saves/.config/ppsspp/PSP/SYSTEM/ppsspp.ini
GFX=vulkan
KHZ=1800000
BALLAST=0
MINFREE=3456
OUT=""
EXTRA=""
PROFILE=0
COOL=0
while getopts "r:t:c:g:k:b:m:o:a:pw:" o; do
	case $o in
	r) ROUNDS=$OPTARG ;; t) EMU=$OPTARG ;; c) INI=$OPTARG ;; g) GFX=$OPTARG ;; k) KHZ=$OPTARG ;;
	b) BALLAST=$OPTARG ;; m) MINFREE=$OPTARG ;; o) OUT=$OPTARG ;; a) EXTRA=$OPTARG ;; p) PROFILE=1 ;; w) COOL=$OPTARG ;;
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
export LD_LIBRARY_PATH=/usr/trimui/lib:/usr/lib:/lib
# The config is copied, so the live one can change during a long run without affecting it.
cp "$INI" "$OUT/config.ini"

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
	echo "# $(date) khz=$KHZ gfx=$GFX emu=$EMU rounds=$ROUNDS ballast=$BALLAST cool=$COOL extra=$EXTRA"
	echo "# kernel $(uname -v) fw $(cat /etc/version 2>/dev/null)"
	echo "# $(grep -E 'MemTotal|MemAvailable' /proc/meminfo | tr -s ' ' | tr '\n' ' ')"
	for b in $BUILDS; do echo "# build ${b#*=}: $(md5sum "${b%%=*}" | cut -c1-12) $(ls -l "${b%%=*}" | awk '{print $5}')"; done
	for b in $BUILDS; do case "$b" in (*@*) echo "# config ${b#*@}: $(grep -E '^(CPUSpeed|SkipGPUReadbackMode|InflightFrames|AnisotropyLevel|MultiThreading|SeparateSASThread|GraphicsBackend) ' "${b#*@}" | tr -s ' ' | tr '\n' ';')" ;; esac; done
	printf 'label\tgame\tround\temu_s\twall_s\tfps\tuser_s\tsys_s\tmaxrss_kb\tmemavail_min_kb\tpswpin\tpswpout\ttemp_max_mc\tfreq_min_khz\tonline_ok\tgpu_avg\tgpu3d_avg\trc\n'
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
			PROF=""
			[ "$PROFILE" = 1 ] && PROF="--profile-log=$LOG.prof"
			if [ "$COOL" != 0 ]; then
				i=0
				while [ "$(cat /sys/class/thermal/thermal_zone0/temp)" -ge "$COOL" ] && [ $i -lt 300 ]; do
					sleep 2
					i=$((i + 1))
				done
			fi
			sync
			echo 3 >/proc/sys/vm/drop_caches # every run reads the disc and caches cold
			set -- $(vmstat_swap)
			SI0=$1
			SO0=$2
			sample >"$LOG.samples" &
			SAMPLER=$!
			# shellcheck disable=SC2086
			busybox time -f "TIME %e %U %S %M" "$BIN" "$ISO" --graphics="$GFX" --appendconfig="$CFG" \
				--state="$STATE" --timeout-emulated="$EMU" --timeout-wall=$((EMU * 10 + 60)) --frame-stats \
				$PROF $EXTRA $GARGS </dev/null >"$LOG.out" 2>"$LOG.err"
			RC=$?
			kill $SAMPLER 2>/dev/null
			wait $SAMPLER 2>/dev/null
			SAMPLER=""
			set -- $(vmstat_swap)
			SI=$(($1 - SI0))
			SO=$(($2 - SO0))
			# "Frame stats: N flips in S emulated seconds, wall W s, ..." (wall from process start), and with
			# the trimui headless patch "Frame stats: S emulated seconds took W s of wall time from the load",
			# which leaves out boot and state load. The second is used when present.
			FS=$(grep -h 'flips in' "$LOG.out" "$LOG.err" | head -1)
			FT=$(grep -h 'of wall time from the load' "$LOG.out" "$LOG.err" | head -1)
			EMUS=$(echo "$FS" | sed -n 's/.*flips in \([0-9.]*\) emulated.*/\1/p')
			WALL=$(echo "$FS" | sed -n 's/.*wall \([0-9.]*\)s.*/\1/p')
			if [ -n "$FT" ]; then
				WALL=$(echo "$FT" | sed -n 's/.*took \([0-9.]*\)s of wall.*/\1/p')
			fi
			FLIPS=$(echo "$FS" | sed -n 's/.*stats: \([0-9]*\) flips.*/\1/p')
			FPS=$(awk -v f="${FLIPS:-0}" -v e="${EMUS:-0}" 'BEGIN{ if (e > 0) printf "%.2f", f / e; else print "NA" }')
			set -- $(grep -h '^TIME' "$LOG.err" | tail -1)
			US=${3:-NA}
			SY=${4:-NA}
			RSS=${5:-NA}
			STATS=$(awk '
				{ if (NR == 1 || $1 < ma) ma = $1; if ($2 > tp) tp = $2; if (NR == 1 || $3 < fq) fq = $3
				  if ($4 != "0-3") bad = 1; g3 += $5; ge += $6; n++ }
				END { if (n == 0) { print "NA NA NA NA NA NA"; exit }
				      printf "%d %d %d %d %.1f %.1f\n", ma, tp, fq, bad ? 0 : 1, g3 / n, ge / n }' "$LOG.samples")
			set -- $STATS
			printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
				"$LABEL" "$NAME" "$r" "${EMUS:-NA}" "${WALL:-NA}" "$FPS" "$US" "$SY" "$RSS" "$1" "$SI" "$SO" \
				"$2" "$3" "$4" "$5" "$6" "$RC" | tee -a "$OUT/results.tsv"
		done
	done
	r=$((r + 1))
done
echo "results: $OUT/results.tsv"
