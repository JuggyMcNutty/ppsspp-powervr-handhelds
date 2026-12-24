# Suggested spruceOS default configs

`ppsspp-<device>.ini` for the six spruceOS platforms that run `PPSSPPSDL_TrimUI` (Brick, Brick Pro, Smart Pro,
XU20, MagicX Zero 28/40). They are spruceOS's own `Emu/PSP/default_configs/SYSTEM/ppsspp-<device>.ini`
(as of spruceOS 4.7.0) with these values changed:

| Key | spruceOS | Here | Why |
|---|---|---|---|
| `GraphicsBackend` | `0 (OPENGL)` | `3 (VULKAN)` | Vulkan no longer stutters on these devices (the PowerVR present fix), and 2.0 honours the ini |
| `CPUSpeed` | `111` | `0` | The emulated CPU at its real 222 MHz. 111 gained nothing measurable in GTA VCS or Peace Walker and halved Crash Tag Team Racing's own frame rate (23 instead of 40 fps) |
| `SkipGPUReadbackMode` | `1` | `0` | Readbacks some games need. Skipping them gained nothing measurable |
| `SkipGPUReadbacks` | `True` | `False` | The 1.x key for the same thing; 2.0 ignores it |
| `InternalResolution` | `2`, `0` on XU20 and Zero 28/40 | `1` | The PSP's own resolution. `0` picks one to fit the screen |
| `FrameSkip`, `AutoFrameSkip` | `2`, `True` | `0`, `False` | With spruceOS's values, GTA VCS drew 13 frames a second instead of 23, and Crash Tag Team Racing 12 instead of 37 |

`CPUSpeed` is `0` already on XU20 and Zero 28/40. Measurements: `../docs/performance.md` and "Verified on a Brick Pro"
in `../README.md`.

## Installing

- **New installs:** replace the files in `Emu/PSP/default_configs/SYSTEM/`. spruceOS copies each one to
  `Saves/.config/ppsspp/PSP/SYSTEM/` when it's missing there (before 4.6.0, only when the whole `PSP` folder is).
- **Existing installs** keep `Saves/.config/ppsspp/PSP/SYSTEM/ppsspp-$PLATFORM.ini`, which
  `load_ppsspp_configs` copies to `ppsspp.ini` on every launch. On spruceOS 4.6.0 and later, delete that file and
  the next start gets the suggested one. That resets PPSSPP's other settings, but not the controls, saves or
  savestates. To move everyone over without touching their other settings, spruceOS can run this once (for example
  from `load_ppsspp_configs`):

  ```sh
  sed -i -e 's/^CPUSpeed = 111$/CPUSpeed = 0/' \
         -e 's/^SkipGPUReadbackMode = 1$/SkipGPUReadbackMode = 0/' \
         -e 's/^SkipGPUReadbacks = True$/SkipGPUReadbacks = False/' \
         -e 's/^FrameSkip = 2$/FrameSkip = 0/' \
         -e 's/^AutoFrameSkip = True$/AutoFrameSkip = False/' \
         -e 's/^InternalResolution = 2$/InternalResolution = 1/' \
         "$PPSSPP_LIVE_SYSTEM_DIR/ppsspp-$suffix.ini"
  ```

  It only changes values that are still spruceOS's. The backend stays OpenGL, which works but renders less
  accurately; only a fresh config picks Vulkan.
