#!/bin/sh
# feprof.sh NAME ROM STATE SECONDS -- frontend with --jit-profile (+ chains), spruce's menu paused.
# Needs a build with jit-profile-host-chains.patch applied, copied to /mnt/SDCARD/bench/feprof/ with
# assets/. Writes NAME.jit (report after AFTER s, default 35) and NAME.prof there; read the report with
# devtools/jitprof_symbolize.py NAME.jit PPSSPPSDL_TrimUI.debug.
D=/mnt/SDCARD/bench/feprof
cd $D || exit 1
export HOME=/mnt/SDCARD/bench/home LD_LIBRARY_PATH=/usr/trimui/lib:/usr/lib:/lib PPSSPP_JIT_PROFILE_CHAINS=1 PPSSPP_JIT_PROFILE_AFTER=${AFTER:-35}
FROZEN=""
for p in $(pgrep -f 'spruce/scripts/principal.sh') $(pgrep -f 'flip/bin/MainUI'); do kill -STOP "$p" && FROZEN="$FROZEN $p"; done
sh /mnt/SDCARD/Emu/PSP/ppsspp2/cpu.sh 1800000 >/dev/null
rm -f $D/$1.jit $D/$1.prof
./PPSSPPSDL_TrimUI "$2" --fullscreen --appendconfig=/mnt/SDCARD/bench/cfg/c0-r0.ini --state="$3" \
	--jit-profile=$D/$1.jit --profile-log=$D/$1.prof > $D/$1.log 2>&1 &
P=$!
sleep "$4"
kill -TERM $P
i=0; while kill -0 $P 2>/dev/null && [ $i -lt 30 ]; do sleep 0.5; i=$((i + 1)); done
kill -0 $P 2>/dev/null && { echo "did not exit, killing"; kill -9 $P; }
wait $P; echo "exit status $?"
kill -CONT $FROZEN
ls -la $D/$1.jit 2>&1
