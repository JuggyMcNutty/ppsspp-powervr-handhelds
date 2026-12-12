# Shared paths for the TrimUI build scripts. Source this.
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034
#
# SRC is the PPSSPP checkout this trimui/ directory lives in. WORK holds everything generated: the
# toolchain and sysroot (.cache), build trees (build) and output (dist). It defaults to SRC/trimui/work
# (git-ignored); point it elsewhere with TRIMUI_WORK=/path to keep the multi-GB build out of the tree.
TRIMUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DEFAULT="$(cd "$TRIMUI/.." && pwd)"
WORK="${TRIMUI_WORK:-$TRIMUI/work}"
CACHE="$WORK/.cache"
TC_NAME=aarch64--glibc--bleeding-edge-2021.05-1   # GCC 10.3, glibc 2.33 (== device)
TC="$CACHE/$TC_NAME"
SYSROOT="$CACHE/sysroot"        # Bootlin sysroot + TrimUI SDK graphics/alsa bits
PREFIX="$SYSROOT/usr"
BUILD="$WORK/build"
DIST="$WORK/dist"
JOBS="${JOBS:-$(nproc)}"
# The toolchain file finds the toolchain and sysroot through this.
export TRIMUI_CACHE="$CACHE"
# Only the cross tools: $TC/bin also has a target python3 that can't run on the host and would shadow the
# host's for every script that sources this.
if [ -d "$TC/bin" ]; then
	mkdir -p "$CACHE/xbin"
	for t in "$TC"/bin/aarch64-linux-*; do ln -sf "$t" "$CACHE/xbin/"; done
	export PATH="$CACHE/xbin:$PATH"
fi
# The device to deploy to and benchmark on. spruceOS's ssh login (uid 0).
DEVICE="${DEVICE:-spruce@192.168.1.191}"
DEVICE_PW="${DEVICE_PW:-happygaming}"
