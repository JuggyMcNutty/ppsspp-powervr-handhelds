# Port PPSSPP 2.0 to TrimUI (spruceOS / TinaLinux, PowerVR GE8300): plan and status

> Written before this moved into the fork: `PPSSPP/` is the repository root, and `trimui/README.md` the
> current documentation.

**Status, 2026-12-12: done and ready for handoff.** The current documentation is `trimui/README.md`: build,
changes, testing, open items and spruce integration. This file records the original plan and how it turned
out.

## Goal (as agreed)

- Drop-in replacement for `Emu/PSP/PPSSPPSDL_TrimUI` (+ `assets/`) on every spruceOS device that runs it.
- Vulkan is the primary backend; GLES is the fallback.
- SDL3 linked statically, so the deliverable is just the binary and `assets/`.
- Dev deploys go to `/mnt/SDCARD/Emu/PSP/ppsspp2/`. The live binary is replaced only at the end, with a
  backup.
- Handoff: a working binary plus notes. No PR to spruce or upstream yet.

## Steps

- [x] 0. Moved `upstream/PPSSPP` to `PPSSPP/`, on branch `trimui`.
- [x] 1. Toolchain: Bootlin GCC 10.3 / glibc 2.33 + TrimUI SDK sysroot. A container wasn't needed.
- [x] 2. `vkprobe`: the libvulkan trampoline is 1.0-only, but the driver is 1.3. `VK_KHR_display` works.
- [x] 3. SDL3 + `pvrfb` video driver: window, GLES, Vulkan surface, gamepad, audio.
- [x] 4. PPSSPP 2.0 GLES build boots.
- [x] 5. Vulkan bring-up; Vulkan is the default.
- [x] 6. spruce patches ported (signals, Guide button, GL copy crash).
- [x] 7. Packaging, deploy script, README.

## Beyond the plan

- **Black screen** on the device: the display layer blended per pixel. Fixed inside `pvrfb` (global alpha
  255), so spruce's `setalpha` is no longer needed.
- **Vulkan stutter on fast camera motion**, also present in spruce's 1.20.3 Vulkan builds. The PowerVR
  `VK_KHR_display` WSI flips to frames before they finish rendering. Fixed in PPSSPP commit `2dbb1e41f8`;
  measured with `trimui/probe/panmon.c`.
- **Judder from the CPU governor**: spruce's menu loop drops the CPU to 1.0–1.4 GHz when a game is started
  outside its launcher. Documented, and `run.sh` pins 1.8 GHz like spruce's PSP "Performance" mode.
- **Default config recommendation:** 1x resolution, no frameskip, Vulkan.

## Open

See "Not yet verified / open" in `trimui/README.md`:
- the other devices (resolutions, rotation, controller mappings).
- residual frame pacing.
- the live swap (`deploy.sh --live`).
