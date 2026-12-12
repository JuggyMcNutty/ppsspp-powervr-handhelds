#!/bin/sh
# mkstate.sh -- play a game in the dev build to save a benchmark savestate, in a home of its own.
#
#   mkstate.sh setup            create /mnt/SDCARD/bench/home from the live config (once)
#   mkstate.sh <game.chd> [ppsspp args...]   play it there (extra args like --cpu-mhz=111); save with SELECT+R (slot shown on screen), quit with SELECT+X
#   mkstate.sh list             the states saved so far
#
# The home is a copy of spruce's live PPSSPP config with the accurate settings (CPUSpeed = 0,
# SkipGPUReadbackMode = 0), plus copies of SAVEDATA (so your game progress is there) and the shader
# caches. The live config, saves and states are not touched. CPU at 1.8 GHz, four cores, as run.sh.
DIR="$(cd "$(dirname "$0")" && pwd)"
LIVE=/mnt/SDCARD/Saves/.config/ppsspp/PSP
BHOME=/mnt/SDCARD/bench/home
BPSP=$BHOME/.config/ppsspp/PSP

setup() {
	mkdir -p "$BPSP/SYSTEM" "$BPSP/PPSSPP_STATE"
	sed -e 's/^CPUSpeed = .*/CPUSpeed = 0/' \
		-e 's/^SkipGPUReadbackMode = .*/SkipGPUReadbackMode = 0/' \
		-e 's/^SkipGPUReadbacks = .*/SkipGPUReadbacks = False/' \
		"$LIVE/SYSTEM/ppsspp.ini" > "$BPSP/SYSTEM/ppsspp.ini"
	cp "$LIVE/SYSTEM/controls.ini" "$BPSP/SYSTEM/controls.ini"
	rm -rf "$BPSP/SAVEDATA" "$BPSP/SYSTEM/CACHE"
	cp -r "$LIVE/SAVEDATA" "$BPSP/SAVEDATA"
	[ -d "$LIVE/SYSTEM/CACHE" ] && cp -r "$LIVE/SYSTEM/CACHE" "$BPSP/SYSTEM/CACHE"
	grep -E '^(CPUSpeed|SkipGPUReadbackMode|GraphicsBackend|InternalResolution|FrameSkip) ' "$BPSP/SYSTEM/ppsspp.ini"
	echo "home ready: $BHOME"
}

case "${1:-}" in
setup) setup; exit 0 ;;
list) ls -la "$BPSP/PPSSPP_STATE" 2>/dev/null | grep -v undo; exit 0 ;;
''|-*) sed -n '2,10p' "$0"; exit 2 ;;
esac

[ -f "$BPSP/SYSTEM/ppsspp.ini" ] || setup
export HOME=$BHOME
export LD_LIBRARY_PATH="/usr/trimui/lib:/usr/lib:/lib:$DIR"
cd "$DIR" || exit 1
if pgrep -f "MainUI" >/dev/null; then killall -STOP MainUI 2>/dev/null; STOPPED=1; fi
/mnt/SDCARD/spruce/scripts/asound-setup.sh "$HOME" >/dev/null 2>&1
sh ./cpu.sh 1800000 >/dev/null
BIN="${BIN:-./PPSSPPSDL_TrimUI}"
( sleep 5; while pidof "$(basename "$BIN")" >/dev/null; do sh ./cpu.sh 1800000 >/dev/null; sleep 2; done ) &
ROM=$1; shift
# BIN=/mnt/SDCARD/Emu/PSP/PPSSPPSDL_TrimUI runs spruce's live build instead (to compare behaviour).
BIN="${BIN:-./PPSSPPSDL_TrimUI}"
"$BIN" "$ROM" --fullscreen --pause-menu-exit "$@" > /tmp/mkstate.log 2>&1
RC=$?
[ -n "$STOPPED" ] && killall -CONT MainUI 2>/dev/null
echo "exit code $RC; states:"
ls -la "$BPSP/PPSSPP_STATE" | grep -v undo
