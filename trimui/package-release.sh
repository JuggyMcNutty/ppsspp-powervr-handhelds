#!/bin/bash
# package-release.sh -- zip a release from work/dist, laid out like the SD card.
#
#   package-release.sh TAG
#
# Writes $WORK/release/ppsspp-powervr-handhelds-TAG.zip:
#   Emu/PSP/PPSSPPSDL_TrimUI, Emu/PSP/assets/            (drop-in for spruceOS)
#   Emu/PSP/default_configs/SYSTEM/ppsspp-<device>.ini   (suggested defaults, see spruce-configs/README.md)
#   README-spruce.md
# and next to it the unstripped PPSSPPSDL_TrimUI.debug and SHA256SUMS. Checks the binary first: it must be
# built from a clean checkout at HEAD, need at most GLIBC_2.33, and have no dependencies beyond the known set.
set -euo pipefail
source "$(dirname "$0")/env.sh"
TAG=${1:?usage: package-release.sh TAG}
BIN="$DIST/PPSSPPSDL_TrimUI"
[ -f "$BIN" ] && [ -d "$DIST/assets" ] || {
	echo "no build in $DIST; run build-ppsspp.sh" >&2; exit 1
}

# The binary's version string must be this checkout's, clean.
want=$(git -C "$SRC_DEFAULT" describe --always --dirty)
case "$want" in *-dirty)
	echo "the checkout has uncommitted changes ($want)" >&2; exit 1
	;;
esac
have=$(grep -m1 -aoE 'v[0-9]+(\.[0-9]+)+(-[a-z]+\.[0-9]+)?-[0-9]+-g[0-9a-f]+(-dirty)?' "$BIN" || true)
[ "$have" = "$want" ] || {
	echo "binary is $have, checkout is $want: rebuild" >&2; exit 1
}

# Both lists sorted the same way (LC_ALL=C), so the comparison doesn't depend on the locale's collation.
deps=$(readelf -d "$BIN" | awk '/NEEDED/{gsub(/[][]/, "", $5); print $5}' | LC_ALL=C sort | tr '\n' ' ')
allowed=$(printf '%s\n' ld-linux-aarch64.so.1 libEGL.so.1 libGLESv2.so.2 libc.so.6 libdl.so.2 libm.so.6 \
	libpthread.so.0 librt.so.1 | LC_ALL=C sort | tr '\n' ' ')
[ "$deps" = "$allowed" ] || {
	echo "unexpected dependencies: $deps" >&2; exit 1
}
maxglibc=$(readelf -V "$BIN" | grep -oE 'GLIBC_[0-9.]+' | sort -uV | tail -1)
[ "$maxglibc" = GLIBC_2.33 ] || {
	echo "needs $maxglibc (max GLIBC_2.33)" >&2; exit 1
}
versions=$(readelf -V "$BIN")
grep -qE 'GLIBCXX|CXXABI' <<<"$versions" && {
	echo "depends on libstdc++" >&2; exit 1
}

OUT="$WORK/release"
STAGE="$OUT/stage-$TAG"
rm -rf "$STAGE"
mkdir -p "$STAGE/Emu/PSP/default_configs/SYSTEM"
cp "$BIN" "$STAGE/Emu/PSP/PPSSPPSDL_TrimUI"
cp -r "$DIST/assets" "$STAGE/Emu/PSP/assets"
cp "$TRIMUI"/spruce-configs/ppsspp-*.ini "$STAGE/Emu/PSP/default_configs/SYSTEM/"
cp "$TRIMUI/spruce-configs/README.md" "$STAGE/README-spruce.md"
ZIP="$OUT/ppsspp-powervr-handhelds-$TAG.zip"
rm -f "$ZIP"
(cd "$STAGE" && zip -qr -X "$ZIP" Emu README-spruce.md)
cp "$DIST/PPSSPPSDL_TrimUI.debug" "$OUT/PPSSPPSDL_TrimUI-$TAG.debug"
(cd "$OUT" && sha256sum "$(basename "$ZIP")" "PPSSPPSDL_TrimUI-$TAG.debug" >"SHA256SUMS-$TAG")
rm -rf "$STAGE"
echo "$have, $maxglibc, deps: $deps"
ls -la "$OUT"
cat "$OUT/SHA256SUMS-$TAG"
