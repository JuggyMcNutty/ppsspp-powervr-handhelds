#!/bin/bash
# Fetch the Bootlin toolchain and the TrimUI tg5040 SDK, and assemble the sysroot.
set -euo pipefail
source "$(dirname "$0")/env.sh"
mkdir -p "$CACHE"; cd "$CACHE"
if [ ! -x "$TC/bin/aarch64-linux-gcc" ]; then
	curl -fLO "https://toolchains.bootlin.com/downloads/releases/toolchains/aarch64/tarballs/$TC_NAME.tar.bz2"
	tar xjf "$TC_NAME.tar.bz2"
fi
if [ ! -d tg5040-sdk/usr ]; then
	curl -fLO https://github.com/spruceUI/PPSSPP-spruce/releases/download/sdk-toolchains/SDK_usr_tg5040_a133p.tgz
	mkdir -p tg5040-sdk && tar xzf SDK_usr_tg5040_a133p.tgz -C tg5040-sdk
fi
if [ ! -f "$SYSROOT/.done" ]; then
	rm -rf "$SYSROOT"
	cp -a "$TC/aarch64-buildroot-linux-gnu/sysroot" "$SYSROOT"
	chmod -R u+w "$SYSROOT"
	SDK=tg5040-sdk/usr
	# Only what we need from the vendor SDK: EGL/GLES (PowerVR) and ALSA headers + link stubs.
	cp -a $SDK/include/EGL $SDK/include/GLES $SDK/include/GLES2 $SDK/include/GLES3 $SDK/include/alsa "$PREFIX/include/"
	[ -d $SDK/include/KHR ] && cp -a $SDK/include/KHR "$PREFIX/include/"
	for l in libEGL.so* libGLESv2.so* libIMGegl.so* libsrv_um.so* libusc.so* libglslcompiler.so* libasound.so*; do
		cp -a $SDK/lib/$l "$PREFIX/lib/" 2>/dev/null || true
	done
	mkdir -p "$PREFIX/lib/pkgconfig"
	cp $SDK/lib/pkgconfig/{egl,glesv2,alsa}.pc "$PREFIX/lib/pkgconfig/"
	sed -i 's|^prefix=.*|prefix=/usr|' "$PREFIX"/lib/pkgconfig/{egl,glesv2,alsa}.pc
	# The SDK's egl.pc is a Mali leftover (-lGLESv2 -lUMP).
	sed -i 's|^Libs:.*|Libs: -L${libdir} -lEGL|' "$PREFIX/lib/pkgconfig/egl.pc"
	sed -i 's|^Libs:.*|Libs: -L${libdir} -lGLESv2|' "$PREFIX/lib/pkgconfig/glesv2.pc"
	touch "$SYSROOT/.done"
fi
echo "sysroot ready: $SYSROOT"
