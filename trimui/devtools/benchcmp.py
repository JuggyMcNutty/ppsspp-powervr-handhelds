#!/usr/bin/env python3
"""Summarize and compare bench.sh results (frontend runs: speed 1.00 = full speed, p95ms = 95th
percentile frame time; older headless runs: uncapped speed).

  benchcmp.py results.tsv [more.tsv ...] [--base LABEL]

Rows from all files are pooled by (label, game). For each game and label it prints the median speed
(emulated seconds per wall second; 1.00 = exactly full speed, uncapped), the spread over rounds
(max-min as % of the median, the noise floor), median CPU time, peak RSS, lowest MemAvailable, swap
activity and the hottest CPU temperature. With --base, each other label also gets its speed change against
the base, in %. Runs with a bad exit code, a CPU clock below the target or cores offline are flagged.
"""
import argparse
import csv
import statistics
import sys


def load(paths):
    rows = []
    for p in paths:
        try:
            with open(p) as f:
                lines = [ln for ln in f if not ln.startswith("#")]
        except OSError as e:
            raise SystemExit(f"benchcmp: {e}") from e
        rows.extend(csv.DictReader(lines, delimiter="\t"))
    return rows


def num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def med(vals):
    vals = [v for v in vals if v is not None]
    return statistics.median(vals) if vals else None


def fmt(v, spec):
    return format(v, spec) if v is not None else "NA"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="+")
    ap.add_argument("--base")
    a = ap.parse_args()
    rows = load(a.files)
    if not rows:
        raise SystemExit("no rows")

    groups = {}
    labels = []
    games = []
    for r in rows:
        if r["label"] not in labels:
            labels.append(r["label"])
        if r["game"] not in games:
            games.append(r["game"])
        groups.setdefault((r["game"], r["label"]), []).append(r)
    if a.base and a.base not in labels:
        raise SystemExit(f"no label {a.base}; have {', '.join(labels)}")

    freq_target = max((num(r["freq_min_khz"]) or 0) for r in rows)
    print(f"{'game':<12} {'label':<14} {'n':>2} {'speed':>6} {'spread':>7} {'vs base':>8} {'cpu_s':>6} "
          f"{'rss_MB':>6} {'avail_MB':>8} {'swpin':>6} {'swpout':>6} {'temp':>5} {'gpu%':>5} {'p95ms':>6}  flags")
    geo = {lab: [] for lab in labels}
    for g in games:
        base_speed = None
        if a.base and (g, a.base) in groups:
            base_speed = med([speed(r) for r in groups[(g, a.base)]])
        for lab in labels:
            rs = groups.get((g, lab))
            if not rs:
                continue
            sp = [speed(r) for r in rs]
            m = med(sp)
            valid = [v for v in sp if v is not None]
            spread = (max(valid) - min(valid)) / m * 100 if m and len(valid) > 1 else None
            vs = (m / base_speed - 1) * 100 if m and base_speed and lab != a.base else None
            if m and base_speed:
                geo[lab].append(m / base_speed)
            cpu = med([add(num(r["user_s"]), num(r["sys_s"])) for r in rs])
            rss = max((num(r["maxrss_kb"]) or 0) for r in rs) / 1024
            avail = min((num(r["memavail_min_kb"]) or 0) for r in rs) / 1024
            si = sum(int(num(r["pswpin"]) or 0) for r in rs)
            so = sum(int(num(r["pswpout"]) or 0) for r in rs)
            temp = max((num(r["temp_max_mc"]) or 0) for r in rs) / 1000
            g3 = med([num(r.get("gpu_avg", r.get("gpu3d_avg"))) for r in rs])
            p95 = med([num(r.get("ms_p95")) for r in rs])
            flags = []
            if any(r["rc"] not in ("0", "1") for r in rs):
                flags.append("rc=" + ",".join(sorted({r["rc"] for r in rs})))
            if any((num(r["freq_min_khz"]) or 0) < freq_target for r in rs):
                flags.append("clock-drop")
            if any(r["online_ok"] != "1" for r in rs):
                flags.append("cores-offline")
            if any(v is None for v in sp):
                flags.append("no-stats")
            print(f"{g:<12} {lab:<14} {len(rs):>2} {fmt(m, '6.3f')} {fmt(spread, '6.1f')}% "
                  f"{fmt(vs, '+7.1f') + '%' if vs is not None else '        '} {fmt(cpu, '6.1f')} "
                  f"{rss:6.0f} {avail:8.0f} {si:6d} {so:6d} {temp:5.1f} {fmt(g3, '5.1f')} {fmt(p95, '6.1f')}  {' '.join(flags)}")
    if a.base:
        for lab in labels:
            if lab != a.base and geo[lab]:
                gm = statistics.geometric_mean(geo[lab])
                print(f"geomean {lab} vs {a.base}: {(gm - 1) * 100:+.1f}% over {len(geo[lab])} games")


def speed(r):
    e, w = num(r["emu_s"]), num(r["wall_s"])
    return e / w if e and w else None


def add(x, y):
    return x + y if x is not None and y is not None else None


if __name__ == "__main__":
    sys.exit(main())
