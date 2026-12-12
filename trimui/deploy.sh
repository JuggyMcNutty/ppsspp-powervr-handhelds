#!/bin/bash
# Deploy dist/ to the device.
#   deploy.sh          -> /mnt/SDCARD/Emu/PSP/ppsspp2: binary, assets, run.sh and the test tools
#                         (devtools/*.sh, panmon). spruce keeps running its own PPSSPPSDL_TrimUI.
#   deploy.sh --live   -> replaces Emu/PSP/PPSSPPSDL_TrimUI + assets, backing up the 1.20.3 ones once
#                         to Emu/PSP/.ppsspp-1.20.3/
set -euo pipefail
source "$(dirname "$0")/env.sh"
SSH=(sshpass -p "$DEVICE_PW" ssh -o StrictHostKeyChecking=no "$DEVICE")
EMU=/mnt/SDCARD/Emu/PSP
put() { # src dst
	tar -C "$(dirname "$1")" -cf - "$(basename "$1")" | "${SSH[@]}" "mkdir -p '$2' && tar -C '$2' -xf -"
}
if [ "${1:-}" = "--live" ]; then
	"${SSH[@]}" "cd $EMU && if [ ! -d .ppsspp-1.20.3 ]; then mkdir .ppsspp-1.20.3 && cp -a PPSSPPSDL_TrimUI assets .ppsspp-1.20.3/; fi"
	"${SSH[@]}" "mkdir -p $EMU/.staging"
	put "$DIST/assets" "$EMU/.staging"
	put "$DIST/PPSSPPSDL_TrimUI" "$EMU/.staging"
	"${SSH[@]}" "cd $EMU && rm -rf assets && mv .staging/assets assets && mv .staging/PPSSPPSDL_TrimUI PPSSPPSDL_TrimUI && rmdir .staging && sync"
	echo "live install done (backup in $EMU/.ppsspp-1.20.3)"
else
	D=$EMU/ppsspp2
	"${SSH[@]}" "rm -rf $D/assets; mkdir -p $D"
	put "$DIST/assets" "$D"
	put "$DIST/PPSSPPSDL_TrimUI" "$D"
	put "$TRIMUI/run.sh" "$D"
	for f in "$TRIMUI"/devtools/*.sh; do put "$f" "$D"; done
	aarch64-linux-gcc -O2 -o "$BUILD/panmon" "$TRIMUI/probe/panmon.c"
	put "$BUILD/panmon" "$D"
	"${SSH[@]}" "chmod +x $D/*.sh $D/panmon $D/PPSSPPSDL_TrimUI && sync"
	echo "deployed to $D"
fi
