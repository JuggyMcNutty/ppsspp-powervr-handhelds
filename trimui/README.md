# PPSSPP 2.0 for the PowerVR handhelds (TrimUI, spruceOS)

This is the `trimui/` directory of [JuggyMcNutty/ppsspp-powervr-handhelds](https://github.com/JuggyMcNutty/ppsspp-powervr-handhelds),
a fork of [hrydgard/ppsspp](https://github.com/hrydgard/ppsspp). The default branch, `trimui`, is upstream
plus the commits below and this directory.

Drop-in replacement for `Emu/PSP/PPSSPPSDL_TrimUI` + `Emu/PSP/assets` on spruceOS, for every device that runs
that binary: TrimUI Smart Pro, Brick, Brick Pro, MagicX Zero 28/40, XU20.

Hardware and OS:
- Allwinner A133P, 4x Cortex-A53, PowerVR Rogue GE8300
- TinaLinux, glibc 2.33, fbdev only (no KMS)

Status, 2026-12-23: branch `trimui` is on upstream 2.0.2, tested on the Smart Pro and the Brick Pro (1 GB) but not
released yet (the latest release, v2.0.1-trimui.2, is on 2.0.1). Both backends work on both devices. Use Vulkan:
it's the default, its stutter in spruce's 1.20 builds is fixed, and it renders more accurately here than OpenGL
("OpenGL runs in ES 2 mode"). Prebuilt binaries are on the
[releases page](https://github.com/JuggyMcNutty/ppsspp-powervr-handhelds/releases).

The deliverable has two parts:
- **`work/dist/PPSSPPSDL_TrimUI`**: one binary with SDL3, SDL3_ttf, FreeType, HarfBuzz and libstdc++ linked in
  statically. Its only dynamic dependencies are glibc (max `GLIBC_2.33`), `libEGL.so.1` and `libGLESv2.so.2`;
  Vulkan is loaded at runtime with `dlopen`. `work/dist/PPSSPPSDL_TrimUI.debug` is the same binary unstripped.
- **`work/dist/assets/`**: the 2.0 assets. The 1.20 assets lack the new UI atlas and fonts.

## Layout

| Path | What |
|---|---|
| `..` (the repo) | hrydgard/ppsspp `v2.0.2` plus our commits, branch **`trimui`** (below) |
| `trimui/env.sh` | Paths shared by the scripts (toolchain, sysroot, `work/`, device address) |
| `trimui/setup-sysroot.sh` | Downloads the Bootlin toolchain and the TrimUI SDK, assembles `work/.cache/sysroot` |
| `trimui/build-sdl3.sh` | Static SDL 3.4.22 (+ `sdl3/0001-video-add-pvrfb-driver.patch`) and SDL3_ttf 3.2.2 |
| `trimui/build-ppsspp.sh` | Configures and builds PPSSPP -> `work/dist/` (LTO on); variants (`VARIANT=`, `LTO=0`, `PGO=`, `HEADLESS=1`) |
| `trimui/toolchain.cmake` | CMake cross toolchain file |
| `trimui/deploy.sh` | Copies `work/dist/` (+ test tools) to the device |
| `trimui/run.sh` | On-device launcher for the dev build (mirrors spruce's `run_ppsspp`) |
| `trimui/devtools/` | On-device: `cpu.sh` (pin the CPU, all cores online), `menu.sh` (close and reopen spruce's menu), `circle.sh` (stutter test), `bench.sh` (frontend benchmark), `mkstate.sh` (make benchmark states), `dumps.sh` (render the frametests dumps with headless, to check whether a GPU bug workaround is needed). Host: `benchrun.sh` (run a bench and wait for it), `benchcmp.py`, `startup.py` (startup times from its logs), `profsum.py`, `jitprof_symbolize.py`, `dumpsrun.sh` (run `dumps.sh` and wait for it), `dumpscmp.py` |
| `trimui/probe/` | Small C probes: `vkprobe.c`, `sdltest.c`, `panmon.c` (see "Diagnosing"), `ballast.c` (hold the RAM at retail size) |
| `trimui/dev/` | Measurement-only patches and scripts kept out of the code (profiling, timing logs, build variants) |
| `trimui/spruce-configs/` | Suggested `ppsspp-<device>.ini` defaults for spruceOS (accurate settings, Vulkan), with a README |
| `trimui/package-release.sh` | Checks `work/dist/` and zips a release laid out like the SD card |
| `trimui/docs/` | `PLAN.md` (the port), `performance.md` (the performance investigation and its results), `results/` |
| `trimui/work/` | Toolchain, sysroot, build trees, output (git-ignored). `TRIMUI_WORK=/path` puts it elsewhere |

## Build

```sh
git clone --recurse-submodules -b trimui https://github.com/JuggyMcNutty/ppsspp-powervr-handhelds
cd ppsspp-powervr-handhelds
trimui/setup-sysroot.sh   # Bootlin aarch64 GCC 10.3 / glibc 2.33 + TrimUI tg5040 SDK (EGL/GLES/ALSA) -> work/.cache/sysroot
trimui/build-sdl3.sh      # static SDL3 + pvrfb driver and SDL3_ttf into the sysroot
trimui/build-ppsspp.sh    # this checkout -> trimui/work/dist/
trimui/deploy.sh          # -> device:/mnt/SDCARD/Emu/PSP/ppsspp2; --live replaces spruce's binary
```

No container is needed, and the host only needs `cmake`, `ninja`, `git`, `curl` and `sshpass`.

- `build-ppsspp.sh` runs `build-sdl3.sh` itself the first time.
- `RECONFIGURE=1` reruns CMake.
- LTO is on by default (+1.0–1.4 % on the A53, smaller binary); `LTO=0` turns it off.
- A full build takes about 15 minutes on 16 cores.
- The device is reached over spruceOS's ssh (`spruce@<ip>`, which is uid 0). Set `DEVICE=` / `DEVICE_PW=`;
  the defaults in `env.sh` are the dev unit's.

CMake options that matter (set in `build-ppsspp.sh`):

| Option | Effect |
|---|---|
| `USING_GLES2=ON USING_EGL=OFF USING_FBDEV=ON` | GLES through SDL's EGL |
| `VULKAN=ON USE_VULKAN_DISPLAY_KHR=ON` | Vulkan on `VK_KHR_display` |
| `USING_X11_VULKAN=OFF USE_WAYLAND_WSI=OFF PPSSPP_NO_X11=ON` | No window system |
| `HANDHELD_SIGNALS=ON` | Our option: spruce's signal hooks (below) |
| `-static-libstdc++ -static-libgcc` | No C++ runtime dependency on the device |

The output of `build-ppsspp.sh` ends with the binary's dynamic dependencies and highest symbol versions.
Check that the newest is `GLIBC_2.33`.

To make a release, commit everything, build, then `trimui/package-release.sh <tag>`. It refuses a build
that isn't from a clean checkout at HEAD, or that needs more than `GLIBC_2.33` or any new library, and
writes the zip, the `.debug` binary and `SHA256SUMS` to `work/release/`.

## Changes

### PPSSPP, branch `trimui` (`git diff v2.0.2 trimui -- . ':!trimui'`)

All the changes are generic, guarded by platform or vendor, and written so they could go upstream.

1. **Vulkan: run on fbdev handhelds with a 1.0-only libvulkan trampoline**
   - `VulkanLoader.cpp`: the device's `/usr/lib/libvulkan.so.1` is **not the Khronos loader**. It's a 24 KB
     PowerVR trampoline into `libVK_IMG.so` that only exports the Vulkan 1.0 symbols, although the driver is
     Vulkan **1.3.225**. `dlsym(vkEnumerateInstanceVersion)` failed and the driver was treated as 1.0. Missing
     global commands are now fetched through `vkGetInstanceProcAddr(NULL, …)`.
   - `SDLUtil.cpp`: without X11 or Wayland, Vulkan presents through `WINDOWSYSTEM_DISPLAY` (`VK_KHR_display`).
     The display is `dc_sunxi`, with 1 plane, 1280x720, FIFO only and 2 swapchain images.
   - `VulkanContext.cpp`: the DISPLAY surface uses the panel's native mode when none matches the window size.
2. **Handheld frontend hooks, Vulkan default for KHR_display builds**
   - `HANDHELD_SIGNALS` (`SDLMain.cpp`, `SDLJoystick.cpp`, `CMakeLists.txt`), ported from spruce's 1.20 patches:
     - **SIGUSR1** saves state to the current slot, then quits; this is what the game switcher and power
       button use. A second SIGUSR1 quits immediately.
     - **SIGUSR2** opens the pause menu (home button).
     - The gamepad Guide button is left to the OS.
   - `Config.cpp`: Linux builds whose only WSI is `VK_KHR_display` default to Vulkan.
3. **Vulkan: wait for rendering before presenting on the PowerVR VK_KHR_display WSI**
   - This is the fix for the long-standing "Vulkan stutters, GL doesn't" problem on these devices. Details
     are in the next section.
4. **Build: Don't compile all of Core with -fPIC for miniupnpc**
   - A directory-scoped `add_compile_options(-fPIC)` reached every Core source. Within noise alone, but
     lets LTO do a little more (see `docs/performance.md`).
5. **Vulkan: Compile pipelines in parallel on the GE8300 with driver 1.19@6345021**
   - 2.0.1's `PVR_SHADER_COMPILE_RACE` creates shader modules and pipelines one at a time on every PowerVR GPU,
     which doubled the Vulkan game start here. This GPU and driver build don't have the race (see "The PowerVR
     shader compile race on the GE8300"), so they're left out of it. Other GE8300 drivers keep the lock.
6. **MemArena: Keep the PSP's memory in /tmp when /dev/shm is too small for it**
   - Fixes homebrew that crashed with SIGBUS on spruce. Details are in "The PSP's memory and spruce's /dev/shm".
7. **Display: Don't let frameskip skip everything a game draws**
   - With auto frameskip and the PSP's CPU at 111 MHz (spruce's defaults here), Crash Tag Team Racing froze seconds
     after loading a state, on both backends, and then ignored the home button and SIGTERM. It draws two frames
     in one go and then flips twice, so the only flip that didn't skip came when there was nothing to draw.
   - Settings that didn't freeze show as many frames as before. Two fixed skipped frames at 111 MHz show more
     (7 instead of 5 a second).
8. **Serializer: Compress savestates at zstd level 1**
   - spruce's save-and-quit waits for the save. With a 38 MB state that took 10–12 s, and takes 2 s now, for a
     file 9 % bigger. The power button's way ended 5 s after its SIGTERM, half of what spruce waits before it
     kills the emulator; now it's under 1 s.

Dropped in the upstream 2.0.1 merge, because upstream now does the same:
- **The GE8300 GL copy fix** (`thin3d_gl.cpp`): the GE8300 lists `GL_EXT_copy_image` but has no
  `glCopyImageSubDataOES`, which `GLQueueRunner::PerformCopy` calls, so claiming framebuffer copies crashed GL
  (spruce saw it in GoW, Gran Turismo, GTA and Castlevania). 2.0.1 claims them in non-Android GLES builds only
  for `GL_OES_copy_image`, which the GE8300's driver doesn't list, so they stay off.
- **Headless: the `--frame-stats` speed line**: 2.0.1 counts the flips and the wall time from the state load
  itself.

The old spruce patches that 2.0 no longer needs:
- `glGetStringi` guard: upstream now drops to GLES2 when `gl3stubInit` fails.
- fullscreen and hide-cursor patches: SDL3 + pvrfb.
- `no-mute-secondary`: spruce runs one instance.
- `SDL_GL_ALPHA_SIZE 0`: the pvrfb layer fix below covers it.

### Upstream 2.0.2 on these devices

Merged on 2026-12-23 (`180e168725`) without conflicts: 151 upstream commits besides merges, 15 of them in files
our commits also change. Measured on the Smart Pro against the build before the merge (`923f15a392`), old and
new alternating, at 1.8 GHz with accurate settings:

- **Speed in game is unchanged** on Vulkan: +0.1 %, -1.1 %, +0.1 % (GTA VCS, Crash Tag Team Racing, Peace
  Walker; `devtools/bench.sh`, three rounds of 8 s, so noisier than the 2.0.1 runs below;
  `docs/results/frontend-upstream-2.0.2-vulkan-2026-12-23.tsv`). GL wasn't benchmarked.
- **Frame pacing is within the run-to-run spread, and the Vulkan present fix still holds.** In the stutter
  test (GTA VCS), no frame was written to while on screen in any of 18 runs. Frames shown for exactly two
  refreshes: Vulkan 90.7–96.3 %, median 95.4 % (2.0.1: 94.3–97.3 %, median 96.8 %; six runs each), GL
  90.7–95.0 %, median 92.2 % (92.3–94.2 %, median 94.0 %; three runs each). The two 90.7 % runs came first
  (`docs/results/circle-upstream-2.0.2-2026-12-23.tsv`).
- **Shader caches are rebuilt once.** 2.0.2 gives the GL, Vulkan and Metal caches one version number, 70,
  above all the old ones, so each game compiles its shaders and pipelines again on its first start (the
  40–400 ms hitches under "Not yet verified / open").
- A PowerVR Rogue workaround for stencil writes from discarded fragments came and went before 2.0.2
  (`552b73efb1`, reverted in `2bc4b3a0b0` because it cost PowerVR its early depth test), so the GE8300 renders
  as in 2.0.1 there.
- On Vulkan, a framebuffer image that can't be created now asserts (`5ec73d5300`) instead of being handled, so
  running out of GPU memory ends the process. Not seen here (see the 1 GB units below).
- On our `VK_KHR_display` path, a failed acquire or present now recreates the swapchain, and a failed
  recreation is retried. No acquire or present failed in these tests.
- Rechecked on 2.0.2: the pspautotests 3D demos on both backends (with commit 6), GTA VCS on both, Crash Tag Team
  Racing and Peace Walker on Vulkan. The other nine games in "Verified on a Smart Pro" weren't rerun.

### Upstream 2.0.1 on these devices

Measured on the Smart Pro against v2.0-trimui.1 with `devtools/bench.sh` (frontend, 1.8 GHz, accurate
settings; GTA VCS, Crash Tag Team Racing and Peace Walker; `docs/results/frontend-upstream-2.0.1-*.tsv`):

- **Speed in game is unchanged** on both backends. Vulkan: +0.2 %, -0.2 %, 0.0 %; GL: -0.4 %, -0.7 %, -0.1 %
  (VCS, Crash, Peace Walker).
- **Starting a game on Vulkan took about twice as long** in v2.0.1-trimui.1. From the first frame to the game
  running, with the pipeline cache already full: GTA VCS 7.1 → 13.6 s, Peace Walker 8.5 → 16.8 s, Crash
  3.0 → 4.5 s. GL starts as before (about 1 s). Upstream's `PVR_SHADER_COMPILE_RACE`, set for every PowerVR GPU,
  creates shader modules and pipelines one at a time: PowerVR drivers crash in `libufwriter`, or make pipelines
  that draw garbage colors, when several threads compile at once (seen on a GE8320 with driver 1.13 and a
  BXM-8-256 with 1.15). The cache's pipelines (47 to 109 here) take less CPU that way, but no longer use all
  four cores. The GE8300's driver doesn't have the race, so commit 5 turns the lock off here (next section).
- **SAS mixing moved onto the emulator thread.** `SeparateSASThread` became `SASMixingThread`, off by default,
  so the `SeparateSASThread = True` in spruce's configs is ignored now. It makes no measurable difference
  here: with `SASMixingThread` on, the three games ran within 0.5 % of it off.
- Other PowerVR changes that apply here: in GL, a palette lookup that becomes a pass of its own waits on the
  GPU for the passes before it (`PVR_MISSING_PASS_DEPENDENCY`); in Vulkan, the EQUAL depth test workaround
  is skipped for depth drawn in the same pass (upstream measured Split/Second at 2x on a GE8320 going from
  about 80 to 23 ms per frame).
- The shader cache versions didn't change, so existing caches stay valid.
- Checked on the three games above, on both backends. The other nine in "Verified on a Smart Pro" weren't
  rerun.

### The PowerVR shader compile race on the GE8300 (commit 5)

Upstream saw the race on a BXM-8-256 with driver 1.15 (9 of 250 cold-cache runs of a 38-pipeline frame dump
crashed or drew wrong colors) and on a GE8320 with driver 1.13 (5 of about 145): about one pipeline in 1,100.
The GE8300 with driver 1.19@6345021 doesn't show it. Measured with `devtools/dumpsrun.sh`, which renders the 51
frametests dumps with headless on Vulkan, a new process each run, on four cores at 1.8 GHz
(`docs/results/dumps-pvr-shader-compile-race-2026-12-16.tsv`):

| Runs | Pipelines compiled | Of them while another compiled | Crashes | Screenshots unlike the reference |
|---|---|---|---|---|
| 3 with the lock, empty cache (the reference) | 4,536 | none | 0 | none between its runs |
| 20 without, empty cache | 30,240 | 28,593 (up to 8 at once) | 0 | 0 of 1,020 |
| 1 without, empty cache, filling it | 1,588 | 1,509 | 0 | 0 of 51 |
| 12 without, full cache | 19,884 | 18,776 (up to 7 at once) | 0 | 0 of 612 |

At upstream's rate, the 21 empty-cache runs would have gone wrong about 28 times. None did, which puts this
driver's rate, if it has the race at all, below a ninth of that (95 % bound). With a full cache, each dump
starts as a game does, by creating its cached pipelines all at once: 1,323 a run, with no crash and the right
screenshots. (A wrong pipeline only shows when the dump draws with it, and the cache also holds the
pipelines of the same game's other dumps.) v2.0-trimui.1 has no lock either: 93 Vulkan benchmark launches on
this device created 7,254 pipelines from the cache without a crash.

So commit 5 leaves this GPU and driver build out of the workaround, and Vulkan games start as fast as in
v2.0-trimui.1 again, with a full cache (`docs/results/frontend-ge8300-compiles-2026-12-16.tsv`):

| From the first frame to the game running | v2.0-trimui.1 | v2.0.1-trimui.1 | commit 5 |
|---|---|---|---|
| GTA Vice City Stories | 6.9 s | 13.3 s | 6.6 s |
| Crash Tag Team Racing | 2.9 s | 4.5 s | 2.8 s |
| Peace Walker | 8.8 s | 16.6 s | 8.4 s |

Speed in game is the same as v2.0.1-trimui.1's (0.0 %, -0.3 %, 0.0 %).

### The PowerVR Vulkan present bug (commit 3)

**Symptom:** on Vulkan, fast camera motion stutters. Running in a circle in GTA Vice City Stories shows it
well. GL is smooth, the FPS counter reads a steady 30/30, and game speed is 100%.

**Cause:** the PowerVR display WSI (Rogue DDK 1.19) flips the display plane to a presented image **without
waiting for the present's `pWaitSemaphores`**. The panel then scans out frames the GPU is still rendering.
EGL waits for rendering, which is why GL is fine.

**How it was found:**
- `trimui/probe/panmon.c` watches which `/dev/fb0` buffer the panel scans out; the WSI flips by panning fb0.
- While a frame is on screen, it re-hashes that buffer every millisecond.
- On Vulkan, 45–85 of every 600 shown frames changed 12–29 ms after they appeared.
- On GL the count was 1 of 568.

**Fix:** `vkQueueWaitIdle` right before `vkQueuePresentKHR`, only when presenting on `WINDOWSYSTEM_DISPLAY`
with an IMGTEC device. The present is issued from the render thread, so emulation isn't blocked.

**Result:** 0–4 of 600 frames, at the same emulation speed (100%).

**Ruled out along the way:**
- Swapchain image reuse (waiting for the panel to scan out a different buffer before drawing): no effect.
  That experiment is in `trimui/dev/`.
- Refresh rate: `fbset` claims 63 Hz, but the panel measures 59.93 Hz.
- `InflightFrames`: no effect once the CPU clock is controlled.
- Anisotropy and depth raster: no effect at 1x.

**Cost of the fix**, measured later in the frontend (`docs/performance.md`): it moves about 16 ms per frame
of waiting onto the render thread, but the games are limited by the emulator thread, so removing it again
gains nothing (GTA VCS, Crash Tag Team Racing and Peace Walker within 2 %, inside the noise). It stays.

### The PSP's memory and spruce's /dev/shm (commit 6)

PPSSPP keeps the emulated PSP's memory in a shared-memory file. On the Smart Pro the firmware links `/dev/shm`
to `/tmp/shm`, and spruce mounts a 64 MiB tmpfs there at every boot, for PortMaster (`ensure_dev_shm` in its
`helperFunctions.sh`). The file takes up to 40 MiB for a game, but up to 72 MiB with a PSP-2000's 64 MB of RAM,
which homebrew gets (and a game with `MEMSIZE=1` in its PARAM.SFO; none was tried). Running out of room there
is a SIGBUS. With the pspautotests ELF demos:

| | Before | Commit 6 |
|---|---|---|
| PSP firmware installed (`PSP/NAND`) | crash while loading, at 64 MiB | run |
| No firmware | run, at 61 MiB | run |
| No firmware, spruce's save-and-quit (SIGUSR1) | crash, no state written: saving reads all of the RAM | saves, and the state loads |

The file now goes to `/tmp` (a tmpfs of half the RAM) when `/dev/shm` has less room than the file's size and
`/tmp` is a tmpfs with more. The size counts mirrored views too, 212 MiB for a 32 MB game, so with spruce's
mount in place every game's memory is in `/tmp`.

Moving the games made no measurable difference: GTA VCS -0.3 %, Crash Tag Team Racing -0.9 %, Peace Walker
0.0 %, inside the 1–2 % between runs (`docs/results/frontend-memory-in-tmp-2026-12-23.tsv`). The stutter test
gave 95.5 % two-refresh frames on Vulkan and 93.3 % on GL, with none written to while on screen.

### OpenGL runs in ES 2 mode

The driver supports OpenGL ES 3.2, but its `eglGetProcAddress` returns NULL for all core functions (EGL 1.4 only
promises extension functions). PPSSPP needs 104 of them for ES 3, so it falls back to ES 2, and always has here.
Speed doesn't suffer, accuracy does. Of the 51 frametests dumps, which are hard on depth, 21 come out visibly
different from the software renderer on OpenGL (over 2 % of the picture), and 7 on Vulkan
(`docs/results/dumps-backend-accuracy-2026-12-23.tsv`). In Crash Tag Team Racing's hub, OpenGL leaves out the
translucent disc in the bottom left corner: it lies just outside the near plane, and PPSSPP's ways to keep it
need ES 3.

`dev/gles3-core-functions.patch` takes the functions from `libGLESv2` instead. It isn't applied, because the
result is mixed:
- The disc is there, and 12 dumps are off instead of 21. But four get worse, and SOCOM Fireteam Bravo 3 goes from
  right to 71 % off.
- Games run slower: GTA VCS 3.8 %, Crash Tag Team Racing 1.6 %, Peace Walker 7.8 %
  (`docs/results/frontend-gles3-trial-2026-12-23.tsv`). Rendering the dumps with an empty shader cache took 151 s
  instead of 62 s.

### SDL3 `pvrfb` video driver (`trimui/sdl3/0001-video-add-pvrfb-driver.patch`)

2.0 only supports SDL3, and SDL3 has no backend for an fbdev PowerVR blob. `pvrfb` is a small driver
modelled on SDL's Vivante driver:
- one fullscreen window sized from `/dev/fb0`.
- EGL on `EGL_DEFAULT_DISPLAY` with a NULL native window, so the blob's NULL WSEGL presents to fb0.
- Vulkan through `SDL_Vulkan_Display_CreateSurface`.
- input through evdev.

It also answers to the name **`mali`**, so spruce's `SDL_VIDEODRIVER=mali` keeps working.

It forces the display engine's UI layer (channel 1, layer 0, through `/dev/disp`) to **global alpha 255**.
Without that the panel stays black: the GPU writes alpha 0, and the layer blends per pixel by default.
- This is what spruce's external `setalpha 0` did.
- The driver re-checks it once a second.
- `SDL_PVRFB_OPAQUE_LAYER=0` disables it.

## Testing on the device

```sh
trimui/deploy.sh    # binary, assets, run.sh, cpu.sh, circle.sh, panmon -> /mnt/SDCARD/Emu/PSP/ppsspp2
ssh spruce@<device ip>
cd /mnt/SDCARD/Emu/PSP/ppsspp2
./run.sh "/mnt/SDCARD/Roms/PSP/<game>.chd"          # add --graphics=gles3 for GL, -d for a debug log
```

- `run.sh` logs to `/tmp/ppsspp2.log`, and closes spruce's menu while the game runs (`menu.sh`).
- spruce's own launcher keeps running its own `PPSSPPSDL_TrimUI` until `deploy.sh --live`.

**Always test with the CPU at spruce's PSP clock.** spruce runs PSP in "Performance" mode (1.8 GHz;
"Overclock" is 2.0 GHz). A game started over ssh bypasses that, and spruce's menu loop (`principal.sh` →
`set_smart`) keeps dropping the CPU to 1.0–1.4 GHz. That causes its own judder, which is easy to mistake
for a renderer bug.
- `run.sh` holds 1.8 GHz while the game runs. Set `CPU_KHZ=2000000` for Overclock, or `CPU_KHZ=0` to leave
  the clock alone.
- `sh cpu.sh restore` puts spruce's menu governor back.

**Stutter test:** save a state where the camera can rotate freely (SELECT+R in game), then run:

```sh
sh circle.sh mytest "/mnt/SDCARD/Roms/PSP/<game>.chd" /path/to/state.ppst vulkan   # or gles3
```

It holds the left stick for about 20 s and reports how many refreshes each shown frame stayed up (a 30 fps
game should show 2 every time) and how many frames were written to while on screen (should be about 0).
- It uses a home of its own, with your settings but no savestates. With `AutoLoadSaveState` on (spruce's default),
  PPSSPP loads the game's newest state in the home over the one it's given.
- While the stick is held, `trimui_inputd` is stopped, so the pad's buttons don't respond. It sends the
  stick's real position whenever it changes, about every 16 ms for a stick that jitters at rest (the dev
  unit's left stick rests near +5000), and that replaces the injected one.
- Watch that the player runs in a circle. If they don't, the stick never reached the game and the numbers
  don't measure fast camera motion.

## Diagnosing

- `trimui/probe/vkprobe.c`: Vulkan instance and device versions, extensions, displays, planes and modes;
  creates a display swapchain and measures presents. `vkprobe libvulkan.so.1 3`. With `PROBE_PAN=1` it
  prints which fb0 buffer is on screen at each acquire.
- `trimui/probe/panmon.c`: logs every real panel flip (fb0 pan offset), the time since the last flip, a
  content hash, whether the frame repeats or goes backwards, and whether it changed while on screen.
- `trimui/probe/sdltest.c`: SDL3 smoke test: `gl` window, `vk` surface, `audio` tone, gamepad names.
- PPSSPP's own tools work on the device: `--profile-log=FILE` (frame profiler, then read it with
  `Tools/profile_report.py` or `devtools/profsum.py`), `--state=FILE`, `-d` (debug log).
- `--jit-profile=FILE`: the emulator thread's hot JIT blocks and host functions. The SDL frontend crashes
  on exit with it on, before the report is written; `dev/jit-profile-host-chains.patch` adds
  `PPSSPP_JIT_PROFILE_AFTER=SECONDS` (write it while running) and call chains, and `dev/feprof.sh` runs it.
  `devtools/jitprof_symbolize.py` names the host functions from the `.debug` binary.
- `trimui/dev/timing-instrumentation-and-experiments.patch`: env-gated per-frame logs for Vulkan
  present/acquire, GL swaps and in-game speed (`PPSSPP_PRESENT_LOG`, `PPSSPP_ACQUIRE_LOG`,
  `PPSSPP_STATS_LOG`), plus the scan-out-wait experiment.

## Verified on a Smart Pro (spruceOS 4.4.2)

- GLES 3.2 (`PowerVR Rogue GE8300, build 1.19@6345021`) and Vulkan 1.3 both render the UI, the pspautotests
  3D demos, and 12 commercial games, all reaching in-game:
  - Call of Duty RtV, Castlevania DXC, Crash Tag Team Racing, Def Jam FFNY, Family Guy
  - FFT WotL, God of War GoS, Godfather Mob Wars, GTA LCS, GTA VCS
  - Hot Shots Golf OT2, MGS Peace Walker
- At 1x resolution, no frameskip and 1.8 GHz, most of the games run at full speed in ordinary play. The heaviest
  scenes don't: measured in the frontend with accurate settings, GTA VCS on a busy street runs at about 77 %
  (23 of 30 fps), Crash Tag Team Racing's hub at about 66 %, Peace Walker's first area at about 80 %. The
  limit is the emulator thread on the Cortex-A53, not the GPU or the Vulkan fix; see
  `docs/performance.md`. A low CPU clock is the first thing to check when a game judders.
- A fresh config picks `GraphicsBackend = 3 (VULKAN)`.
- The gamepad is detected as "Xbox 360 Controller", the same as with SDL2, so the `controls-*.ini` keycodes
  are unchanged.
- ALSA audio works.
- spruce's own `run_ppsspp` path works: `SDL_VIDEODRIVER=mali` and `setalpha 0`, SIGUSR1 save-and-quit (about 2 s
  in GTA VCS), SIGUSR2 pause menu.
- The binary needs at most `GLIBC_2.33`, and has no `GLIBCXX`/`CXXABI` dependencies.

## Verified on a Brick Pro (1 GB, spruceOS 4.7.0, firmware 1.1.2)

On 2026-12-23, with commit 8's build where not noted:

- **Started by spruce's own launcher**, with spruce's config (OpenGL) and with the suggested one (Vulkan), GTA VCS
  and Crash Tag Team Racing run. The home button's signal opens the pause menu, the game switcher's save-and-quit
  takes 1.8–2.3 s, the power button's way ends 0.8 s after its SIGTERM, and the next start loads the save.
- The seven pspautotests 3D demos render on both backends, at the panel's full width (1024x768).
- **Same driver as the Smart Pro** (1.19@6345021), and no shader compile race: in ten runs of the 51 dumps, 14,309 of
  15,120 pipelines compiled while another did, nothing crashed, and all 510 screenshots are the Smart Pro's
  (`docs/results/dumps-brickpro-2026-12-23.tsv`; build `85a79d9531`).
- **1 GB is enough** for these three games. PPSSPP peaked at 333 MB, at least 306 MB stayed available, and at most
  1.6 MB went to swap (build `22ece812d6`, `docs/results/frontend-brickpro-2026-12-23.tsv`).
- **Speed** is close to the Smart Pro's (same build and file):

  | Speed, frames drawn a second | Suggested config (Vulkan) | The same on OpenGL | spruce's config |
  |---|---|---|---|
  | GTA VCS, street | 75 %, 22.6 | 75 %, 22.4 | 80 %, 13.5 |
  | Crash Tag Team Racing, hub | 61 %, 36.6 | 63 %, 38.0 | 78 %, 11.7 |
  | Peace Walker, first area | 80 %, 16.0 | 81 %, 16.2 | 82 %, 13.0 |

  spruce's config runs the game a little faster by drawing far fewer frames.
- **Temperature:** four minutes of GTA VCS without a break reached 62 °C, at 1.8 GHz throughout. The Brick Pro
  throttles from 63 °C (the Smart Pro from 80 °C): an earlier run, while charging, reached 66 °C and dropped to
  1.4 GHz.
- **Stutter test:** no frame was written to while on screen in four runs, and 85–91 % of the frames stayed up for
  two refreshes (`docs/results/circle-brickpro-2026-12-23.tsv`; build `85a79d9531`).

## Not yet verified / open

- **Other devices** (Brick 1024x768 like the Brick Pro, Zero28 640x480 portrait panel, Zero40, XU20 rotated 180):
  - pvrfb takes the size from fb0, and Vulkan uses the panel's native `VK_KHR_display` mode, so plain
    resolution changes should just work.
  - Rotation is left to PPSSPP's display layout, the same as 1.20.3. Not tested on hardware.
  - Zero28/40 and XU20 set `SDL_GAMECONTROLLERCONFIG` in SDL2's format, which SDL3 still accepts. Not tested.
- **Small residual pacing unevenness:** about 5–15% of frames at a 30 fps game are shown for 1 or 3 refreshes
  instead of 2. GL is in the same range, because PPSSPP paces frames by its own clock rather than the panel's
  vblank.
- **First-time pipeline compiles** take 40–400 ms on the GE8300, causing one-off hitches until the game's
  Vulkan pipeline cache (`PSP/SYSTEM/CACHE/*.vkshadercache`) is warm.
- **Other GE8300 drivers:** commit 5 matches driver build 6345021, the one on the Smart Pro dev unit (firmware
  1.1.1) and the Brick Pro (1.1.2). A device or firmware with another build keeps the lock and the slower Vulkan
  start until `devtools/dumpsrun.sh` has checked that build.
- **Heavy scenes run below full speed** at 1.8 GHz (above). Build flags were worth about 1.5 % (LTO, kept);
  the rest would take emulator-side optimisation (bounding-box culling, vertex decode, texture hashing are
  the biggest items at about 7 % each).
- **OpenGL in ES 3 mode** needs the slowdown and the four worse dumps explained first ("OpenGL runs in ES 2 mode").
- **Running out of GPU memory:** since 2.0.2, a Vulkan framebuffer image that can't be allocated ends the process
  (`5ec73d5300`). Not seen on the 1 GB Brick Pro.
- **MGS Peace Walker** needs START on its title screen; one dev unit had a dead START button, which looked
  like the game ignoring input. Not a PPSSPP problem.
- `--jit-profile` segfaults on exit in the SDL frontend (see "Diagnosing").
- `trimui/deploy.sh --live` swaps the build into `Emu/PSP/` on a device, keeping a backup of spruce's 1.20.3
  in `Emu/PSP/.ppsspp-1.20.3/` (done on the dev unit for the first release).

## For spruceOS integration

- **Binary and assets:** replace `Emu/PSP/PPSSPPSDL_TrimUI` and `Emu/PSP/assets/` with the release zip's (or
  `work/dist/`). No other files are needed. A full spruceOS update deletes `Emu/PSP` first
  (`App/-Updater/delete_files.sh`), so they have to be installed again after it.
- **`ppsspp_functions.sh` works unchanged.** `SDL_VIDEODRIVER=mali` and `setalpha 0` are harmless but no
  longer needed.
- **Never run PSP on the "Smart" CPU governor.** Keep `config.json`'s PSP mode at "Performance" (or
  "Overclock").
- **Default configs** (`Emu/PSP/default_configs/SYSTEM/ppsspp-<device>.ini`): suggested files with all of the
  below are in `spruce-configs/` and in the release zip, with the one-line migration for existing users.
  - `GraphicsBackend = 3 (VULKAN)`. The shipped ones say `0 (OPENGL)`, and 2.0 honours that. GL remains the
    fallback, and spruce users with an existing `Saves/.config/ppsspp` keep whatever they had.
  - `InternalResolution = 1`, `FrameSkip = 0`, `AutoFrameSkip = False`. spruce ships 2x with auto frameskip 2 on
    the TrimUI devices, which draws a third to four fifths of the frames (see "Verified on a Brick Pro").
  - `InflightFrames` (spruce ships 3) can stay. On GL, never use 1: it costs about 25% speed.
  - **`CPUSpeed = 0` and `SkipGPUReadbackMode = 0`** (accurate). Most shipped configs lock the PSP CPU at
    111 MHz and skip readbacks. Measured in the frontend: skipping readbacks gains nothing in any game tested,
    and the 111 MHz lock gains nothing in GTA VCS or Peace Walker, while in Crash Tag Team Racing it halves
    the game's own frame rate (about 23 fps instead of 40). The accurate values cost nothing and break
    nothing.
  - spruce copies a default config only when the player has none yet (before 4.6.0, only on a fresh install), then
    keeps `Saves/.config/ppsspp/PSP/SYSTEM/ppsspp-$PLATFORM.ini`. How to move existing users over is in
    `spruce-configs/README.md`.
- **`PSP_BIN` stays `PPSSPPSDL_TrimUI`**, so `button_actions.sh`'s `killall -USR1/-USR2` keep working.
