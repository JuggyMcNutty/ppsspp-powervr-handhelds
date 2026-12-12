#!/bin/sh
# cpu.sh <khz|restore|status>  -- pin the CPU like spruce's Performance/Overclock modes:
# all four cores online, performance governor, fixed clock.
# spruce's menu (DEVICE_MIN_CORES_ONLINE=03 on the A133P devices) leaves cpu1/cpu2 offline; a game started
# over ssh would otherwise run on two cores. "restore" puts spruce's menu state back (cores 0,3,
# conservative 408-1488 MHz).
D=/sys/devices/system/cpu/cpu0/cpufreq

cores() {  # cores <list of cpus to keep online, e.g. 0123>
  for p in /sys/devices/system/cpu/cpu[0-9]*; do
    [ -e "$p/online" ] || continue
    c="${p##*cpu}"
    case "$1" in (*"$c"*) v=1 ;; (*) v=0 ;; esac
    chmod a+w "$p/online" 2>/dev/null
    [ "$(cat "$p/online")" = "$v" ] || echo "$v" > "$p/online"
    chmod a-w "$p/online" 2>/dev/null
  done
}

case "$1" in
status) ;;
restore)
  cores 03
  for f in scaling_governor scaling_min_freq scaling_max_freq; do chmod a+w $D/$f; done
  echo conservative > $D/scaling_governor; echo 408000 > $D/scaling_min_freq; echo 1488000 > $D/scaling_max_freq
  for f in scaling_governor scaling_min_freq scaling_max_freq; do chmod a-w $D/$f; done ;;
''|*[!0-9]*) echo "usage: cpu.sh <khz|restore|status>" >&2; exit 2 ;;
*)
  cores 0123
  for f in scaling_governor scaling_min_freq scaling_max_freq; do chmod a+w $D/$f; done
  echo performance > $D/scaling_governor
  # Raise max before min (or lower min before max) so the pair never crosses.
  if [ "$1" -ge "$(cat $D/scaling_max_freq)" ]; then
    echo $1 > $D/scaling_max_freq; echo $1 > $D/scaling_min_freq
  else
    echo $1 > $D/scaling_min_freq; echo $1 > $D/scaling_max_freq
  fi
  for f in scaling_governor scaling_min_freq scaling_max_freq; do chmod a-w $D/$f; done ;;
esac
echo "cpu: $(cat $D/scaling_governor) $(cat $D/scaling_cur_freq) online $(cat /sys/devices/system/cpu/online)"
