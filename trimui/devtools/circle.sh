#!/bin/sh
# On-device stutter test. Loads a savestate, holds the left stick (the player runs in a circle, so the camera
# rotates and every pixel changes every frame), and records 20 s of real panel flips with panmon while the
# CPU is held at 1.8 GHz (spruce's PSP "Performance" mode).
#
#   circle.sh <tag> <rom> <state.ppst> [vulkan|gles3] [extra ppsspp args...]
#
# Prints, per run:
#   - panel holds: how many refreshes each shown frame stayed up. A 30 fps game should be all 2s;
#     1-then-3 pairs are the judder you see.
#   - "written to while on screen": frames that were still changing while the panel showed them
#     (the PowerVR VK_KHR_display bug fixed in VulkanFrameData.cpp; should be ~0).
# Needs in the same directory: run.sh, cpu.sh, menu.sh, panmon (trimui/probe/panmon.c) and the PPSSPP binary.
TAG=$1; ROM=$2; STATE=$3; BE=${4:-vulkan}
[ -n "$TAG" ] && [ -f "$ROM" ] && [ -f "$STATE" ] || { echo "usage: $0 <tag> <rom> <state.ppst> [vulkan|gles3]"; exit 1; }
shift 3; [ $# -gt 0 ] && shift
D="$(cd "$(dirname "$0")" && pwd)"
cd "$D" || exit 1
# A home of its own, with the player's settings but no savestates: with AutoLoadSaveState on (spruce's default),
# PPSSPP loads the newest one it finds there for the game over the one given here.
export PSP_HOME=/mnt/SDCARD/bench/circle-home
LIVE=/mnt/SDCARD/Saves/.config/ppsspp/PSP/SYSTEM
SYS=$PSP_HOME/.config/ppsspp/PSP/SYSTEM
mkdir -p "$SYS"
cp "$LIVE/ppsspp.ini" "$LIVE/controls.ini" "$SYS/" 2>/dev/null
[ -f "$SYS/ppsspp.ini" ] || { echo "no PPSSPP settings in $LIVE or $SYS"; exit 1; }
killall PPSSPPSDL_TrimUI 2>/dev/null; sleep 1
rm -f /tmp/pan-$TAG.txt
# run.sh holds the CPU at 1.8 GHz for as long as the game runs.
(./run.sh "$ROM" --graphics="$BE" --state="$STATE" "$@" &)
for _ in $(seq 1 15); do pidof PPSSPPSDL_TrimUI >/dev/null && break; sleep 1; done
sleep 25   # boot + state load + shader compile
# The pad's event node (TRIMUI Player1, event3 on the Smart Pro).
EV=$(awk '/^N: /{pad = ($0 ~ /TRIMUI Player1/)} pad && /^H: /{for (i = 1; i <= NF; i++) if ($i ~ /^event/) {print "/dev/input/" $i; exit}}' /proc/bus/input/devices)
# trimui_inputd sends the real stick position whenever it changes. A stick that jitters at rest (the dev
# unit's left stick sits near +5000 and reports a new value every 16 ms) replaces the injected position
# within milliseconds, and the player never moves. Stop it while the stick is held.
INPUTD=$(pidof trimui_inputd)
trap '[ -n "$INPUTD" ] && kill -CONT $INPUTD' EXIT
trap 'exit 1' INT TERM HUP
[ -n "$INPUTD" ] && kill -STOP $INPUTD
{ echo 3 0 -32767; echo 0 0 1; sleep 26; echo 3 0 0; echo 0 0 1; echo 0 0 0; } | /mnt/SDCARD/spruce/bin64/sendevent "${EV:-/dev/input/event3}" &
HOLD=$!
sleep 4
./panmon 20 > /tmp/pan-$TAG.txt
MID=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)
wait $HOLD
[ -n "$INPUTD" ] && kill -CONT $INPUTD
sleep 3
killall PPSSPPSDL_TrimUI 2>/dev/null; sleep 3; killall -9 PPSSPPSDL_TrimUI 2>/dev/null
echo "## $TAG ($BE $*) cpu=$MID"
awk 'NR>1{h=int($1/16.69+0.5); c[h]++; n++} END{printf "panel holds (refreshes per shown frame): 1:%d 2:%d 3:%d 4+:%d -> 2-hold %.1f%% of %d flips\n", c[1], c[2], c[3], n-c[1]-c[2]-c[3], n?100*c[2]/n:0, n}' /tmp/pan-$TAG.txt
awk 'NR>2{n++; if($5=="TEAR")t++} END{printf "written to while on screen: %d of %d\n", t, n}' /tmp/pan-$TAG.txt
