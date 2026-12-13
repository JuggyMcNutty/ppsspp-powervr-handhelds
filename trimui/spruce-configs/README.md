# Suggested spruceOS default configs

`ppsspp-<device>.ini` for the six spruceOS platforms that run `PPSSPPSDL_TrimUI` (Brick, Brick Pro, Smart Pro,
XU20, MagicX Zero 28/40). They are spruceOS's own `Emu/PSP/default_configs/SYSTEM/ppsspp-<device>.ini`
(as of spruceOS 4.4.2) with four values changed:

| Key | spruceOS | Here | Why |
|---|---|---|---|
| `GraphicsBackend` | `0 (OPENGL)` | `3 (VULKAN)` | Vulkan no longer stutters on these devices (the PowerVR present fix), and 2.0 honours the ini |
| `CPUSpeed` | `111` | `0` | The emulated CPU at its real 222 MHz. 111 gained nothing measurable in GTA VCS or Peace Walker and halved Crash Tag Team Racing's own frame rate (23 instead of 40 fps) |
| `SkipGPUReadbackMode` | `1` | `0` | Readbacks some games need. Skipping them gained nothing measurable |
| `SkipGPUReadbacks` | `True` | `False` | The 1.x key for the same thing; 2.0 ignores it |

`InternalResolution = 1`, `FrameSkip = 0` and `AutoFrameSkip = False` were already set.
Measurements: `../docs/performance.md`.

## Installing

- **New installs:** replace the files in `Emu/PSP/default_configs/SYSTEM/`. spruceOS copies that folder to
  `Saves/.config/ppsspp/PSP` only when it doesn't exist yet.
- **Existing installs** keep `Saves/.config/ppsspp/PSP/SYSTEM/ppsspp-$PLATFORM.ini`, which
  `load_ppsspp_configs` copies to `ppsspp.ini` on every launch. To move them over without touching their
  other settings, spruceOS can run this once (for example from `load_ppsspp_configs`):

  ```sh
  sed -i -e 's/^CPUSpeed = 111$/CPUSpeed = 0/' \
         -e 's/^SkipGPUReadbackMode = 1$/SkipGPUReadbackMode = 0/' \
         -e 's/^SkipGPUReadbacks = True$/SkipGPUReadbacks = False/' \
         "$PSP_DIR/ppsspp-$PLATFORM.ini"
  ```

  Users who chose OpenGL themselves keep it; only a fresh config picks Vulkan.
