# Performance on the A133P / GE8300 without losing compatibility

> Working plan, in progress. Paths are from before the move into the fork: `PPSSPP/` is the repository
> root, `build/` and `dist/` are under `trimui/work/`. Benchmark numbers so far are in the README once final.

## Context

The 2.0 port is done (`PLAN.md`, `trimui/README.md`). At 1x, no frameskip, Vulkan and 1.8 GHz, the 12 test
games run at full speed in the scenes tested, but the emulator thread is near its limit on the A53 in GTA VCS.

**Agreed goals:**

- Target: maximum headroom at 1x internal resolution with no frameskip.
- Reference clock: 1.8 GHz. 2.0 GHz is only reported as a side measurement.
- In scope: build flags, system tuning, PPSSPP code changes, default settings.
- Compatibility rule: emulated behaviour never changes. Settings that only affect image quality may be
  lowered.

## Findings that change the baseline

1. **Only two cores were online.** spruce's `SmartPro.cfg` sets `DEVICE_MIN_CORES_ONLINE=03`, and only its
   "Performance" and "Smart" modes bring `0123` back. `cpu.sh` / `run.sh` set the governor and the clock but
   never the cores, so games launched over ssh ran on cpu0 and cpu3 only. The README's measurements may have
   been taken on two cores. Fixed first: `cpu.sh` brings all four online, and every bench sample checks
   `/sys/devices/system/cpu/online` is `0-3`. Nearly all interrupts land on CPU0.
2. **`CPUSpeed = 111`**: the emulated PSP CPU is locked to 111 MHz instead of 222 MHz. Goes back to `0`.
   `compat.ini`'s `[RequireDefaultCPUClock]` already forces 222 for some games regardless.
   `vcs-user-bench.ppst` was probably saved at 111 and is remade at 0.
3. **`SkipGPUReadbackMode = 1`**: skips readbacks some games need. Goes back to `0`. (`SkipGPUReadbacks`
   is a dead 1.x key; 2.0 only reads `SkipGPUReadbackMode`.)
4. **The build is already `-O3`.** `CMAKE_BUILD_TYPE=Release` appends `-O3 -DNDEBUG` after our `OPT=-O2`.
   The question is the reverse one: is `-O2` faster on the A53's small I-cache, and smaller?
5. **About 450 files are compiled `-fPIC` by accident.** `Core/CMakeLists.txt:233`
   (`add_compile_options(-fPIC)` for miniupnpc) is directory-scoped, so it hits all of `Core` (HLE, MIPS, HW,
   ...), plus ffmpeg. In a PIE executable, `-fPIC` keeps GCC from inlining calls between global functions
   (semantic interposition); `-fPIE` doesn't. Candidates: scope the flag to the miniupnpc target
   (upstreamable), `-fno-semantic-interposition`, `-no-pie`. `-fno-plt` and hidden visibility are close to
   no-ops in an executable.
6. **Dead settings.** 2.0 has deleted `SplineBezierQuality`, `SoftwareSkinning` (always on),
   `DisableRangeCulling`, `TextureBackoffCache` (lazy texture cache) and `SkipGPUReadbacks`. The ini files
   still carry them; 2.0 ignores them.
7. **Changing `default_configs` alone doesn't reach existing installs.** spruce copies `default_configs`
   only when `Saves/.config/ppsspp/PSP` doesn't exist; after that `load_ppsspp_configs` /
   `save_ppsspp_configs` shuttle `Saves/.config/ppsspp/PSP/SYSTEM/ppsspp-$PLATFORM.ini`. The accurate values
   need a one-time migration in spruce (a `sed` in `load_ppsspp_configs`).

## What the device gives us

- 4x Cortex-A53, up to 1.8 GHz ("Performance") or 2.0 GHz ("Overclock"). Kernel 4.9.
- **RAM: the test device is a dev unit with 3 GB** (`MemTotal` 3057568 kB; the cmdline says
  `androidboot.dramsize=2048`). **Retail units have 1 GB.** 1 GB of zram (lzo), swappiness 60,
  `min_free_kbytes` 6918, no memory cgroup.
- Kernel has `CONFIG_PERF_EVENTS` off, no schedstats, no ftrace. No `perf`, `gdb`, `strace`. Busybox has
  `taskset`, `chrt`, `renice`.
- GPU: `pll_gpu` at 702 MHz even idle; device tree operating points 700 / 400 / 228 MHz, `dvfs_status = 1`.
  Per-stage utilisation (GEOM / 3D) in `/sys/kernel/debug/pvr/status`. Thermal zones: cpu, gpu, ddr.
- Build: GCC 10.3, `-O3 -mcpu=cortex-a53` (see above), no LTO, no PGO, PIE + `-fPIC` in Core. The frame
  profiler is compiled in. `gcc-ar` / `gcc-ranlib` are in the toolchain.
- Other current settings: `InflightFrames = 3`, `MultiThreading = True`, `SeparateSASThread = True`,
  `AnisotropyLevel = 4`, `AudioBufferSize = 256`.

## Approach

Nothing is kept without a number before and after, and a compatibility pass.

### Retail memory: measure as a 1 GB device

- **`trimui/probe/ballast.c`**: `mlock`s `MemTotal − retail MemTotal` (random-filled as a safety margin,
  though `mlock` already prevents swapping it), held for every benchmark and compatibility run.
  `min_free_kbytes` set to the retail value during runs.
- **To confirm from a retail unit:** `/proc/meminfo` `MemTotal`, zram size, `min_free_kbytes`.
- **Measured per game:** peak RSS (`VmHWM`), lowest `MemAvailable`, `pswpin` / `pswpout` from
  `/proc/vmstat`. Target: no swapping during play.
- Binary size and RSS recorded for each build variant; memory-for-speed trades judged at 1 GB.

### Phase 1: benchmark harness

- **Primary tool: cross-built `PPSSPPHeadless`**, which supports `--graphics=vulkan` offscreen
  (`VulkanGraphicsContext::SetOffscreen`, no swapchain), so it covers the emulator thread and the Vulkan
  render path, minus present. `--state`, `--timeout-emulated`, `--frame-stats`, `--cpu-mhz`,
  `--profile-log`, `--screenshot-at`. Headless forces test defaults (anisotropy 0, `NO_SKIP`, no sound...),
  so runs pass the device ini with `--appendconfig=`, which wins over them.
- **Frontend at real speed** for what headless can't cover (present, pacing, audio): per-frame emulator
  thread time p50/p95/p99 from `--profile-log`. Optional env-gated unthrottle in `trimui/dev/` that sets
  `PSP_CoreParameter().fastForward` (FIFO-only devices then still emulate and draw every frame).
- **Benchmark set:** one savestate per game, in a scene that is heavy *without input* (driving, cutscenes,
  crowds), since headless has no input. States made with `CPUSpeed = 0`.
- **Per run, also record:** profile categories, GPU GEOM / 3D, CPU temperature and `scaling_cur_freq`,
  online cores, peak RSS, lowest `MemAvailable`, swap activity.
- **`trimui/devtools/bench.sh`**: the set, alternating builds per round, 3+ rounds, medians.
  **`trimui/devtools/benchcmp.sh`** on the host compares two result files.
- **Noise floor:** same binary twice; gains below the spread aren't kept.
- **Sampler** (`trimui/dev/`): there's no perf, so a SIGPROF per-thread CPU-time sampler that records the
  PC, resolved against the `.debug` binary and the JIT block map. Needed before Phase 5.

### Phase 2: baseline and bottleneck

- Four points: `CPUSpeed` 111 / 0 × readbacks skipped / not. At 1 GB with the ballast, plus one 3 GB run.
- Per game, name the limit: emulator thread (JIT, HLE, vertex decode, texture decode), render thread, GPU.

### Phase 3: build

One variable at a time, then combined. Expect a few percent: most emulator time is JIT output, which
build flags don't touch.

- `-fPIC` scoped to miniupnpc / `-fno-semantic-interposition` / `-no-pie`
- `-O2` vs `-O3`
- LTO (`CMAKE_INTERPROCEDURAL_OPTIMIZATION=ON`, `gcc-ar` / `gcc-ranlib`). Check `-ffp-contract=off` on
  `Core/MIPS` survives: pspautotests `cpu/fpu`, `cpu/vfpu` on every LTO build.
- PGO: `-fprofile-generate -fprofile-update=prefer-atomic`, train on the set via headless (clean `exit()`
  writes the `.gcda`), `-fprofile-use -fprofile-partial-training`.
- Optional: newer GCC (12/13) against the same glibc 2.33 sysroot.

No `-ffast-math`; FP flags as upstream.

### Phase 4: system

- **Affinity:** emulator thread and render thread off CPU0 (interrupts), on their own cores; tested with
  `taskset -p` on TIDs first, then a small generic option in PPSSPP if it helps.
- **Priorities:** `nice` for the emulator thread (not `SCHED_FIFO`, which can starve the render thread and
  driver); FIFO is fine for audio.
- **GPU clock:** confirm it stays at 702 MHz under load.
- **Thermal:** 20 minutes of GTA VCS with all four cores and the clock steady.

### Phase 5: PPSSPP code, driven by the sampler and profile

Candidates, each needing evidence first: the `vkQueueWaitIdle` before present vs a fence on the last submit;
render pass load/store ops and mid-frame target switches; pipeline cache warm-up and survival across
SIGUSR1; JIT / vertex decoder / texture decode hot spots; Vulkan render manager overhead.
Changes stay generic, platform/vendor-guarded and upstreamable.

### Phase 6: default settings

- `CPUSpeed = 0`, `SkipGPUReadbackMode = 0`, plus the spruce migration for existing installs.
- Image-quality-only, lowered only on a real gain: `AnisotropyLevel`, `BufferFiltering`.
- Accuracy-neutral, measured: `InflightFrames`, `SeparateSASThread`, `AudioBufferSize`, `MultiThreading`.
- Never as defaults: frameskip, skip buffer effects, JIT disable flags.
- Drop dead keys from the shipped ini files.

## Results so far

Raw files are in `results/` (`devtools/benchcmp.py FILE --base LABEL` prints the tables). All runs:
`PPSSPPHeadless`, Vulkan, uncapped, 1x, 1.8 GHz, all four cores, 1 GB ballast, spruce's menu loop paused.
Speed is emulated seconds per wall second from the state load (1.00 = exactly PSP speed). Spread is
max − min over the rounds, as % of the median.

### Devices

- **Dev unit A** (`192.168.1.211`, no battery): build-flag runs on 2026-12-12. Its START button is dead.
- **Dev unit B** (`192.168.1.191`, battery): everything from 2026-12-13. On TrimUI firmware 1.0.4 it idled
  at 73 °C and throttled in every run, with a broken battery gauge (0 %, 80 °C). Firmware 1.1.1 (kernel
  `#899`, same as unit A) fixed both. Unit B is about 4 % slower than unit A on the same binary, so numbers
  are only compared on one unit.
- Charging heats unit B enough to brush the first trip point (70 °C). Benchmark unplugged; `bench.sh`
  flags any run whose clock dropped.

### Baseline: settings (unit B, 3 rounds, `results/baseline-2026-12-13.tsv`)

| Game, state | CPUSpeed 0, no skip (accurate) | 0, skip readbacks | 111, no skip | 111, skip (spruce's) |
|---|---|---|---|---|
| GTA VCS, street on the bike | **1.075** | 1.076 | 1.059 | 1.064 |
| Crash TTR, hub | **0.913** | 0.914 | 1.760 | 1.766 |
| MGS Peace Walker, first area | **1.818** | 1.815 | 1.819 | 1.823 |

- Spread 0.1–1.2 %. A few runs have 1–4 samples (of about 55) below 1.8 GHz at 80–84 °C, too few to move
  a result.
- **Skipping readbacks gains nothing** in any of the three. `SkipGPUReadbackMode = 0` is free.
- **The 111 MHz lock only matters for Crash**, where it nearly doubles the speed. At the accurate 222 MHz
  Crash can't reach full speed on this hardware (0.91 uncapped). It is the first CPU-bound target.
- GTA VCS has about 7 % headroom in this scene; Peace Walker has plenty.
- Memory: peak RSS about 1 GB, at least 390 MB available, no swapping.
- God of War (main menu) is GPU-bound and runs at a third of its real speed in headless (offscreen
  presents), so it's measured in the frontend: about 35 fps of 60 at 1.8 GHz, GPU 82 % busy.

### Build flags (unit A, GTA VCS old state, 4 rounds)

| Build | vs current | Notes |
|---|---|---|
| `-O2` | +0.2 % | within noise; 10 % smaller code |
| `-fno-semantic-interposition` | +0.3 % | within noise |
| `-fPIC` fix in Core | +0.1 % | within noise alone |
| LTO | +1.0 % | consistent over 4 runs |
| LTO + `-fPIC` fix | **+1.4 %** | kept |

The build was already `-O3` (CMake's Release flags), not `-O2`.

### Where the time goes (GTA VCS, emulator thread, `--jit-profile`)

JIT code about 28 %, bounding-box culling (`ScanBoundingBox`) about 9 %, waiting for the render thread's
frame handoff about 7 %, vertex decode about 5 %, texture hashing and CLUT about 5 %.

## Steps

- [x] 0. All four cores online in `cpu.sh` / `run.sh`; bench checks it. spruce's menu loop paused during
      benchmarks.
- [x] 1. Cross-build `PPSSPPHeadless` (Vulkan offscreen) and check it on the device.
- [ ] 2. Benchmark savestates with `CPUSpeed = 0`. Done: GTA VCS, God of War, Crash TTR, Peace Walker.
      8 to go.
- [x] 3. `ballast.c`, `bench.sh`, `benchcmp.py`; ballast at retail size; noise floor (0.1–1 %).
- [x] 4. Baseline at the four setting points (3 games); bottleneck table to the README at the end.
- [ ] 5. Build: `-fPIC`, `-O2`/`-O3`, LTO done (LTO + `-fPIC` fix kept, +1.4 %). PGO to do.
- [ ] 6. Sampler; system: affinity, priorities, GPU clock, thermal run.
- [ ] 7. Code changes where the profile points, one commit each with numbers.
- [ ] 8. Defaults and the spruce migration; update the ini files.
- [ ] 9. Full compatibility pass, README and `PLAN.md`.

## Verification

- **Speed:** `bench.sh` medians before and after, per game, at 1.8 GHz; final table also at 2.0 GHz.
- **Compatibility, after every kept change:** all 12 games boot and load their state on Vulkan and GLES;
  headless `--screenshot-at` images match the baseline build (1-LSB differences examined, not waved
  through); pspautotests via headless on the device against the pre-change pass list; `frametests.py`.
- **Pacing:** `circle.sh` on GTA VCS: about 0 frames written to while on screen, 2-hold share no worse.
- **Stability:** 20 minutes of GTA VCS, no throttling, no clock drop, four cores online.
- **Memory:** every run at 1 GB with the ballast; no swapping during play, no OOM kills.
- **Packaging:** at most `GLIBC_2.33`, no new dynamic dependencies.
