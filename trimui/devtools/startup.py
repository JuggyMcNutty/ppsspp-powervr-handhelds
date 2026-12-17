#!/usr/bin/env python3
"""Startup times from bench.sh's profile logs (--profile-log), per game and label (the median of the rounds):
seconds from the first frame until the startup pipeline compiles end, and until emulation starts (the first
frame with vblanks). Also the pipelines created before that, their CPU time, and how many threads made them.

    startup.py LOGDIR
"""
import collections
import glob
import os
import re
import statistics
import sys


def run(path):
    t0 = last_pc = first_vb = None
    pipes = 0
    pc_ms = 0.0
    threads = set()
    with open(path) as f:
        for line in f:
            if not line.startswith('{"f"'):
                continue
            tm = re.search(r'"t":([0-9.]+)', line)
            if not tm:
                continue
            t = float(tm.group(1))
            if t0 is None:
                t0 = t
            vb = re.search(r'"vblank":\[[0-9.]+,([0-9]+)\]', line)
            if first_vb is None and vb and int(vb.group(1)) > 0:
                first_vb = t
            if first_vb is not None:
                continue
            # One block per thread: count the ones that created pipelines in this frame.
            for i, blk in enumerate(re.split(r'"\(unnamed\)":', line)[1:]):
                m = re.search(r'"pipeline_create":\[([0-9.]+),([0-9]+)\]', blk.split("}")[0])
                if m:
                    pc_ms += float(m.group(1))
                    pipes += int(m.group(2))
                    last_pc = t
                    threads.add(i)
    if t0 is None or first_vb is None:
        return None
    compiles_end = last_pc - t0 if last_pc is not None else 0.0
    return compiles_end, first_vb - t0, pipes, pc_ms / 1000, len(threads)


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    res = collections.defaultdict(list)
    for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.prof"))):
        label, game, _ = os.path.basename(path)[:-len(".prof")].split(".")
        try:
            r = run(path)
        except OSError as e:
            raise SystemExit(f"startup: {e}") from e
        if r:
            res[(game, label)].append(r)
    print(f"{'game':6} {'label':7} {'compiles_end_s':>14} {'emu_start_s':>11} {'pipelines':>9} "
          f"{'compile_cpu_s':>13} {'threads':>7}")
    for (game, label), rows in sorted(res.items()):
        def med(i):
            return statistics.median(r[i] for r in rows)
        print(f"{game:6} {label:7} {med(0):>14.1f} {med(1):>11.1f} {med(2):>9.0f} {med(3):>13.1f} "
              f"{max(r[4] for r in rows):>7}")


if __name__ == "__main__":
    main()
