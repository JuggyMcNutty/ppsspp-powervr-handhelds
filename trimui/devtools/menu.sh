#!/bin/sh
# menu.sh close|open -- keep spruce's menu out of a test, as it is while a game runs.
# close: stops its loop (principal.sh, which also resets the CPU clock) and closes PyUI (MainUI). Prints "closed",
#        or nothing if a script above this one has closed it already (and will open it).
# open:  resumes the loop, which starts PyUI again.
# A PyUI that's only stopped keeps its 46 MB, and acts on every button pressed meanwhile when it's resumed.
LOOP=$(pgrep -f 'spruce/scripts/principal.[s]h')
case "$1" in
close)
	for p in $LOOP; do
		grep -q '^State:[[:space:]]*T' "/proc/$p/status" && exit 0
	done
	# shellcheck disable=SC2086
	[ -n "$LOOP" ] && kill -STOP $LOOP
	killall -q MainUI
	echo closed
	;;
open)
	# shellcheck disable=SC2086
	[ -n "$LOOP" ] && kill -CONT $LOOP
	;;
*) echo "usage: menu.sh close|open" >&2; exit 2 ;;
esac
exit 0
