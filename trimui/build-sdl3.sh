#!/bin/bash
# Build static SDL3 (+ pvrfb video driver) and SDL3_ttf (+ bundled FreeType/HarfBuzz) into the sysroot.
set -euo pipefail
source "$(dirname "$0")/env.sh"
SDL_TAG=release-3.4.22
TTF_TAG=release-3.2.2
cd "$CACHE"
if [ ! -d SDL3/.git ]; then
	git clone --depth 1 -b $SDL_TAG https://github.com/libsdl-org/SDL SDL3
fi
if ! grep -q SDL_VIDEO_DRIVER_PVRFB SDL3/src/video/SDL_video.c; then
	git -C SDL3 -c user.email=t@t -c user.name=trimui am "$TRIMUI"/sdl3/*.patch
fi
if [ ! -d SDL3_ttf/.git ]; then
	git clone --depth 1 -b $TTF_TAG --recurse-submodules --shallow-submodules https://github.com/libsdl-org/SDL_ttf SDL3_ttf
fi
git -C SDL3_ttf submodule update --init --depth 1 external/freetype external/harfbuzz

common=(-G Ninja -DCMAKE_TOOLCHAIN_FILE="$TRIMUI/toolchain.cmake" -DCMAKE_BUILD_TYPE=Release
	-DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_POSITION_INDEPENDENT_CODE=ON)

cmake -S SDL3 -B "$BUILD/sdl3" "${common[@]}" \
	-DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
	-DSDL_PVRFB=ON -DSDL_UNIX_CONSOLE_BUILD=ON -DSDL_VIVANTE=OFF -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF -DSDL_OPENGL=OFF \
	-DSDL_OPENGLES=ON -DSDL_VULKAN=ON -DSDL_OFFSCREEN=ON -DSDL_DUMMYVIDEO=ON \
	-DSDL_ALSA=ON -DSDL_ALSA_SHARED=ON -DSDL_PULSEAUDIO=OFF -DSDL_PIPEWIRE=OFF -DSDL_JACK=OFF -DSDL_SNDIO=OFF \
	-DSDL_OSS=OFF -DSDL_LIBUDEV=OFF -DSDL_DBUS=OFF -DSDL_IBUS=OFF -DSDL_LIBURING=OFF -DSDL_HIDAPI_LIBUSB=OFF \
	-DSDL_CAMERA=OFF -DSDL_GPU=OFF -DSDL_RENDER_GPU=OFF -DSDL_RENDER_VULKAN=OFF
cmake --build "$BUILD/sdl3" -j"$JOBS"
cmake --install "$BUILD/sdl3" >/dev/null

cmake -S SDL3_ttf -B "$BUILD/sdl3_ttf" "${common[@]}" -DSDL3_DIR="$PREFIX/lib/cmake/SDL3" \
	-DBUILD_SHARED_LIBS=OFF -DSDLTTF_VENDORED=ON -DSDLTTF_HARFBUZZ=ON -DSDLTTF_PLUTOSVG=OFF \
	-DSDLTTF_SAMPLES=OFF -DSDLTTF_INSTALL=ON
cmake --build "$BUILD/sdl3_ttf" -j"$JOBS"
cmake --install "$BUILD/sdl3_ttf" >/dev/null
echo "SDL3 + SDL3_ttf installed to $PREFIX"
