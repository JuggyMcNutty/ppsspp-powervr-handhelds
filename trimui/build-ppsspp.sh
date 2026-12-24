#!/bin/bash
# Cross-build PPSSPP (SDL3 frontend) for the PowerVR TrimUI devices -> dist/PPSSPPSDL_TrimUI + dist/assets
set -euo pipefail
source "$(dirname "$0")/env.sh"
# SRC: another checkout of PPSSPP (e.g. a copy with one change reverted, for a variant).
SRC="${SRC:-$SRC_DEFAULT}"
BUILD_TYPE="${BUILD_TYPE:-Release}"
# The optimization level. CMake's Release flags are reduced to -DNDEBUG below, so this is the only one
# (they used to append -O3 after it, so the old OPT=-O2 builds were really -O3).
OPT="${OPT:--O3}"
# Build variants for benchmarking, each in its own build tree and output directory:
#   VARIANT=name   -> build/ppsspp-name, dist/variants/name (the default build is build/ppsspp, dist/)
#   EXTRA_CFLAGS / EXTRA_LDFLAGS   added to the compile / link flags
#   LTO=1 (default) link-time optimization: +1.0-1.4 % on the A53 and a smaller binary. LTO=0 to
#                  turn it off. gcc-ar / gcc-ranlib come from the toolchain file.
#   PGO=gen|use    profile-guided optimization; profiles in PGO_DIR (default build/pgo-<variant>)
VARIANT="${VARIANT:-}"
EXTRA_CFLAGS="${EXTRA_CFLAGS:-}"
EXTRA_LDFLAGS="${EXTRA_LDFLAGS:-}"
LTO="${LTO:-1}"
PGO="${PGO:-}"
if [ -n "$VARIANT" ]; then
	B="$BUILD/ppsspp-$VARIANT"
	DIST="$DIST/variants/$VARIANT"
else
	B="$BUILD/ppsspp"
fi
PGO_DIR="${PGO_DIR:-$BUILD/pgo-${VARIANT:-default}}"
case "$PGO" in
'') ;;
gen)
	# Atomic counter updates: the emulator, render and SAS threads share code. The .gcda files land in
	# GCOV_PREFIX on the device (with GCOV_PREFIX_STRIP), and are copied back to PGO_DIR.
	EXTRA_CFLAGS="$EXTRA_CFLAGS -fprofile-generate -fprofile-update=prefer-atomic"
	EXTRA_LDFLAGS="$EXTRA_LDFLAGS -fprofile-generate"
	;;
use)
	[ -d "$PGO_DIR" ] || {
		echo "no profiles in $PGO_DIR" >&2; exit 1
	}
	EXTRA_CFLAGS="$EXTRA_CFLAGS -fprofile-use -fprofile-dir=$PGO_DIR -fprofile-partial-training -Wno-missing-profile"
	EXTRA_LDFLAGS="$EXTRA_LDFLAGS -fprofile-use"
	;;
*)
	echo "PGO must be gen or use" >&2; exit 1
	;;
esac
# HEADLESS=1 also builds PPSSPPHeadless (benchmarks, pspautotests) -> dist/PPSSPPHeadless.
HEADLESS="${HEADLESS:-0}"
# ONLY_HEADLESS=1 builds just PPSSPPHeadless (benchmark variants).
ONLY_HEADLESS="${ONLY_HEADLESS:-0}"
[ "$ONLY_HEADLESS" = 1 ] && HEADLESS=1
TARGETS=()
[ "$ONLY_HEADLESS" = 1 ] || TARGETS+=(PPSSPPSDL)
[ "$HEADLESS" = 1 ] && TARGETS+=(PPSSPPHeadless)

if [ ! -f "$PREFIX/lib/libSDL3.a" ]; then
	"$TRIMUI/build-sdl3.sh"
fi

# -ffile-prefix-map: log lines and asserts name their source file, without the build machine's path to it.
LTO_CMAKE=$([ "$LTO" = 1 ] && echo ON || echo OFF)
# Reconfigure when asked, for variants, and when an existing tree was configured with another LTO setting.
if [ ! -f "$B/build.ninja" ] || [ "${RECONFIGURE:-0}" = 1 ] || [ -n "$VARIANT" ] ||
	! grep -q "^CMAKE_INTERPROCEDURAL_OPTIMIZATION:[A-Z]*=$LTO_CMAKE\$" "$B/CMakeCache.txt" 2>/dev/null ||
	{ [ "$HEADLESS" = 1 ] && ! grep -q "^HEADLESS:BOOL=ON" "$B/CMakeCache.txt"; }; then
	cmake -S "$SRC" -B "$B" -G Ninja \
		-DCMAKE_TOOLCHAIN_FILE="$TRIMUI/toolchain.cmake" \
		-DCMAKE_BUILD_TYPE="$BUILD_TYPE" -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
		-DCMAKE_C_FLAGS="$OPT -ffunction-sections -fdata-sections -ffile-prefix-map=$SRC/= $EXTRA_CFLAGS" \
		-DCMAKE_CXX_FLAGS="$OPT -ffunction-sections -fdata-sections -ffile-prefix-map=$SRC/= $EXTRA_CFLAGS" \
		-DCMAKE_C_FLAGS_RELEASE="-DNDEBUG" -DCMAKE_CXX_FLAGS_RELEASE="-DNDEBUG" \
		-DCMAKE_EXE_LINKER_FLAGS="-Wl,--gc-sections -static-libstdc++ -static-libgcc $EXTRA_LDFLAGS" \
		-DCMAKE_INTERPROCEDURAL_OPTIMIZATION="$LTO_CMAKE" \
		-DCMAKE_PREFIX_PATH="$PREFIX" \
		-DSDL3_DIR="$PREFIX/lib/cmake/SDL3" -DSDL3_ttf_DIR="$PREFIX/lib/cmake/SDL3_ttf" \
		-DUSING_GLES2=ON -DUSING_EGL=OFF -DUSING_FBDEV=ON \
		-DVULKAN=ON -DUSE_VULKAN_DISPLAY_KHR=ON -DUSING_X11_VULKAN=OFF -DUSE_WAYLAND_WSI=OFF -DPPSSPP_NO_X11=ON \
		-DCMAKE_DISABLE_FIND_PACKAGE_X11=ON -DCMAKE_DISABLE_FIND_PACKAGE_Wayland=ON \
		-DCMAKE_DISABLE_FIND_PACKAGE_Fontconfig=ON -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON \
		-DUSE_SYSTEM_LIBPNG=OFF -DUSE_SYSTEM_ZSTD=OFF -DUSE_SYSTEM_LIBZIP=OFF -DUSE_SYSTEM_SNAPPY=OFF \
		-DUSE_SYSTEM_FFMPEG=OFF -DUSE_SYSTEM_MINIUPNPC=OFF -DUSE_DISCORD=OFF \
		-DHEADLESS="$([ "$HEADLESS" = 1 ] && echo ON || echo OFF)" -DUNITTEST=OFF -DBUILD_TESTING=OFF \
		-DMOBILE_DEVICE=OFF -DHANDHELD_SIGNALS=ON
fi
cmake --build "$B" -j"$JOBS" --target "${TARGETS[@]}"

mkdir -p "$DIST"
if [ "$ONLY_HEADLESS" != 1 ]; then
	cp "$B/PPSSPPSDL" "$DIST/PPSSPPSDL_TrimUI.debug"
	aarch64-linux-strip -s -o "$DIST/PPSSPPSDL_TrimUI" "$B/PPSSPPSDL"
fi
if [ "$HEADLESS" = 1 ]; then
	cp "$B/PPSSPPHeadless" "$DIST/PPSSPPHeadless.debug"
	aarch64-linux-strip -s -o "$DIST/PPSSPPHeadless" "$B/PPSSPPHeadless"
fi
rm -rf "$DIST/assets"
if [ -d "$B/assets" ]; then cp -r "$B/assets" "$DIST/assets"; else cp -r "$SRC/assets" "$DIST/assets"; fi

MAIN="$DIST/PPSSPPSDL_TrimUI"
[ "$ONLY_HEADLESS" = 1 ] && MAIN="$DIST/PPSSPPHeadless"
echo "--- dynamic deps:"
readelf -d "$MAIN" | awk '/NEEDED/{print $5}'
echo "--- highest symbol versions:"
readelf -V "$MAIN" | grep -oE "(GLIBC|GLIBCXX|CXXABI)_[0-9.]+" | sort -uV | tail -3
ls -la "$DIST"
for f in "$DIST"/PPSSPPSDL_TrimUI "$DIST"/PPSSPPHeadless; do
	if [ -f "$f" ]; then aarch64-linux-size "$f"; fi
done
