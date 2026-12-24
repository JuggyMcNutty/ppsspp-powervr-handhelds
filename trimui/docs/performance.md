# Performance on the A133P / GE8300: investigation and results

Concluded 2026-12-13. The question was how much headroom PPSSPP 2.0 has on the PowerVR handhelds at 1x,
without frameskip and without changing emulated behaviour, and what could be gained from build flags,
system tuning, code and settings.

**Short answer:** the heavy scenes of the heaviest games run below full speed at 1.8 GHz, the limit is the
emulator thread on the Cortex-A53, and nothing that keeps emulation accurate gives more than a few percent.
Build flags gave about 1.5 % (LTO, kept). The accurate settings (`CPUSpeed = 0`, `SkipGPUReadbackMode = 0`)
cost nothing. The Vulkan present fix costs nothing. Raw results are in `results/`; `devtools/benchcmp.py
FILE --base LABEL` prints the tables.

## How it was measured

- **The real frontend** (`devtools/bench.sh`): `PPSSPPSDL_TrimUI` fullscreen on a savestate, Vulkan, the
  panel's FIFO swap, normal pacing, `--profile-log`. Speed is the emulated time the profiler counted
  (vblanks × 1001/60000 s) over the wall time of a 25 s window starting 12 s after the game starts running
  (the first frame with vblanks; until 2026-12-16 it was the first frame, which let a slower start, like
  2.0.1's one-at-a-time pipeline creation on PowerVR, count as slow emulation): 1.00 = full speed. Plus the
  95th-percentile frame time. 3 rounds, spread 0–0.5 %.
- **Headless was tried first and dropped.** `PPSSPPHeadless` renders offscreen with no frame pacing; GTA
  VCS measured 1.07× uncapped there and 0.77 in the frontend on the same scene. The headless results kept
  in `results/headless-*` are only good for comparing builds against each other.
- **Conditions that mattered:**
  - All four cores online and the clock pinned at 1.8 GHz. spruce's menu leaves cores 1–2 offline and its
    menu loop (`principal.sh` → `set_smart`) keeps resetting the clock; `bench.sh` pauses the loop and
    `cpu.sh` brings the cores up.
  - Cooling. Dev unit B throttled at 70/80 °C trip points, worse while charging; with a fan it stays at
    about 46 °C.
  - TrimUI firmware: unit B on 1.0.4 idled at 73 °C, throttled in every run and had a broken battery gauge;
    1.1.1 fixed both.
  - Units differ by a few percent on the same binary, so numbers are only compared on one unit.
- **Benchmark states** (`devtools/mkstate.sh`, made with accurate settings, no input during the run):
  GTA VCS on a busy street on the bike, Crash Tag Team Racing's hub, MGS Peace Walker's first area with a
  radio call, God of War's main menu.

## Results

### Settings (frontend, unit B with a fan, `results/frontend-baseline-2026-12-13.tsv`)

| Game, state | Accurate: CPUSpeed 0, readbacks on | spruce's: CPUSpeed 111, readbacks skipped |
|---|---|---|
| GTA VCS, street | **0.764** (23 of 30 fps), p95 49 ms | 0.757 |
| Crash TTR, hub | **0.657** (39 of 60 fps), p95 28 ms | 0.775, but the game halves its own frame rate: about 23 fps, p95 83 ms |
| Peace Walker, first area | **0.802** (16 of 20 fps), p95 63 ms | 0.802 |

- **Skipping readbacks gains nothing.** **The 111 MHz lock gains nothing** for the player: no change in
  GTA or Peace Walker, and in Crash it trades a 40 fps game for a 23 fps one. The accurate values are
  the recommendation.
- God of War's main menu is GPU-bound instead: about 35 of 60 fps, the GPU 82 % busy.

### The Vulkan present fix (`results/frontend-present-wait-2026-12-13.tsv`)

The `vkQueueWaitIdle` before present (commit 3, the stutter fix) puts about 16 ms per frame of waiting on
the render thread. Turning it off (`PPSSPP_NO_PRESENT_WAIT=1` in a test build) changed GTA VCS by −1.6 %,
Crash by −1.8 %, Peace Walker by 0 %, all within noise: the render thread was idle anyway. The fix stays.

### Build flags (headless, unit A, GTA VCS, 4 rounds)

| Build | vs the previous build | |
|---|---|---|
| `-O2` | +0.2 % | within noise; 10 % smaller code |
| `-fno-semantic-interposition` | +0.3 % | within noise |
| `-fPIC` scoped to miniupnpc | +0.1 % | within noise alone (an accidental directory-wide `-fPIC` in Core) |
| LTO | +1.0 % | consistent |
| LTO + `-fPIC` fix | **+1.4 %** | **kept**: LTO is the default in `build-ppsspp.sh` |

The build was already `-O3` (CMake's Release flags come after `OPT`), not `-O2` as assumed.

### Where the time goes

Frontend, GTA VCS, about 40 ms of emulator thread per frame against a 33 ms budget:

| | ms / frame (frame profiler) | share (`--jit-profile`, inclusive) |
|---|---|---|
| PSP code (JIT blocks and the routines they call) | 15 | 29 % |
| GE command processing (display lists) | 12 | 40 % with everything below |
| ↳ draw flush | 9 | 21 % |
| ↳ bounding-box culling (`ScanBoundingBox`) | | 7 % |
| ↳ vertex decode | | 6.5 % |
| ↳ texture apply, hashing, CLUT | 2 | 8 % |
| waiting for the render thread's frame handoff | | 5.6 % |

The render thread is about 11 ms of work per frame plus the present wait; the GPU is 40–50 % busy.
Reaching full speed would take about 25 % off the emulator thread. The biggest single items are a few
percent each, so it would take several emulator-side optimisations together; that's where this stopped.

### Memory

The frontend peaks at 260–270 MB of RSS on OpenGL and 285–335 MB on Vulkan in these scenes. The `maxrss_kb` in
results from before 2026-12-23 is four times too high: BusyBox's `time` takes the kernel's kilobytes for pages.
`bench.sh` reads the peak from `/proc` now.

On a 1 GB Brick Pro (975 MB after reservations), at least 306 MB stayed available and at most 1.6 MB was swapped out
(`results/frontend-brickpro-2026-12-23.tsv`). On the 3 GB unit held to 1 GB with `probe/ballast.c`, GTA VCS and Peace
Walker did swap into zram, so the ballast is stricter than the real thing.

## Not done

- The other 8 games' benchmark states.
- PGO, a newer GCC, thread affinity and priorities, a 20-minute thermal run, 2.0 GHz numbers.
- Emulator-side optimisation of the hot spots above.
- A full compatibility pass beyond the 12 games booting and the stutter test.

## Tools

`devtools/bench.sh` and `benchrun.sh` (frontend benchmark, from the host), `benchcmp.py`, `profsum.py`
(profile log per thread and category), `jitprof_symbolize.py` with `dev/jit-profile-host-chains.patch`
and `dev/feprof.sh` (emulator-thread profile in the frontend), `mkstate.sh` (benchmark states in a
separate home), `probe/ballast.c` (1 GB), `cpu.sh` (clock and cores).
