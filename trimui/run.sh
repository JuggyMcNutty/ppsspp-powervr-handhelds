#!/bin/sh
# On-device test launcher for the dev build in /mnt/SDCARD/Emu/PSP/ppsspp2.
# Mirrors spruce's ppsspp_functions.sh run_ppsspp, but logs to /tmp/ppsspp2.log.
#   run.sh [rom] [extra ppsspp args...]
# The CPU is held at 1.8 GHz (spruce's PSP "Performance" mode) while the game runs: launched over ssh,
# spruce's menu loop (principal.sh -> set_smart) otherwise drops it to 1.0-1.4 GHz, which judders, and spruce's
# menu leaves only cores 0 and 3 online. cpu.sh brings all four online and is re-applied every 2 s.
# CPU_KHZ=2000000 for "Overclock", CPU_KHZ=0 to leave the governor alone.
DIR="$(cd "$(dirname "$0")" && pwd)"
export HOME=/mnt/SDCARD/Saves
export LD_LIBRARY_PATH="/usr/trimui/lib:/usr/lib:/lib:$DIR"
cd "$DIR" || exit 1
CPU_KHZ="${CPU_KHZ:-1800000}"
# spruce's PyUI must let go of the panel and the pad; stop it for the duration.
if pgrep -f "MainUI" >/dev/null; then killall -STOP MainUI 2>/dev/null; STOPPED=1; fi
/mnt/SDCARD/spruce/scripts/asound-setup.sh "$HOME" >/dev/null 2>&1
if [ "$CPU_KHZ" != 0 ] && [ -f ./cpu.sh ]; then
	sh ./cpu.sh "$CPU_KHZ" >/dev/null
	( sleep 5; while pidof PPSSPPSDL_TrimUI >/dev/null; do sh ./cpu.sh "$CPU_KHZ" >/dev/null; sleep 2; done ) &
fi
if [ -n "$1" ] && [ "${1#-}" = "$1" ]; then
	ROM="$1"; shift
	./PPSSPPSDL_TrimUI "$ROM" --fullscreen --pause-menu-exit "$@" > /tmp/ppsspp2.log 2>&1
else
	./PPSSPPSDL_TrimUI --fullscreen "$@" > /tmp/ppsspp2.log 2>&1
fi
RC=$?
[ -n "$STOPPED" ] && killall -CONT MainUI 2>/dev/null
echo "exit code $RC (log: /tmp/ppsspp2.log)"
