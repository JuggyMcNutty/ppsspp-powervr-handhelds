#!/usr/bin/env python3
"""Compare dumps.sh runs (fetched by dumpsrun.sh): crashes, screenshots that differ from the reference label's,
and how much the pipeline compiles overlapped.

    dumpscmp.py DIR [--ref LABEL]

DIR holds runs.tsv, hashes.tsv and logs/LABEL.N.log.gz. The reference label (default "lock") should be runs with
every workaround: a dump whose screenshots differ between its runs is unstable, and not counted. The overlap comes
from the lines VKRGraphicsPipeline::Create logs (end time and duration of each compile).
"""
import argparse
import collections
import gzip
import re
import statistics
from pathlib import Path

PIPE = re.compile(r"^(\d+):(\d+):(\d+)\b.*Pipeline \(x/(\d+)\) time on (.*?): ([0-9.]+) ms")


def read_runs(d):
    runs = {}
    for line in (d / "runs.tsv").read_text().splitlines():
        label, run, rc, fin, secs, temp = line.split("\t")
        runs[(label, int(run))] = dict(rc=int(rc), fin=int(fin), secs=int(secs), temp=int(temp) / 1000)
    return runs


def read_hashes(d):
    h = collections.defaultdict(dict)
    for line in (d / "hashes.tsv").read_text(errors="replace").splitlines():
        label, run, rest = line.split("\t", 2)
        md5, path = rest[:32], rest[34:]
        h[(label, int(run))][path] = md5
    return h


def compiles(log):
    """(start_ms, end_ms) of each logged pipeline compile."""
    out = []
    base = 0
    last = None
    with gzip.open(log, "rt", errors="replace") as f:
        for line in f:
            m = PIPE.match(line)
            if not m:
                continue
            t = (int(m.group(1)) * 60 + int(m.group(2))) * 1000 + int(m.group(3))
            if last is not None and t + base < last - 1800000:
                base += 3600000  # the log's minutes wrapped
            t += base
            last = t
            out.append((t - float(m.group(6)), t))
    return out


def overlap(iv):
    """The most compiles in flight at once, and how many overlapped another by more than 1 ms (the log's
    resolution; a compile's line is written after it ends, so a little overlap shows even when they can't)."""
    ev = sorted([(s, 1) for s, _ in iv] + [(e, -1) for _, e in iv])
    cur = peak = 0
    for _, d in ev:
        cur += d
        peak = max(peak, cur)
    iv = sorted(iv)
    hit = [False] * len(iv)
    for a, (_, e) in enumerate(iv):
        b = a + 1
        while b < len(iv) and iv[b][0] < e - 1:
            hit[a] = hit[b] = True
            b += 1
    return peak, sum(hit)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--ref", default="lock")
    a = ap.parse_args()
    d = Path(a.dir)
    try:
        runs = read_runs(d)
        hashes = read_hashes(d)
    except OSError as e:
        raise SystemExit(f"dumpscmp: {e}") from e
    labels = list(dict.fromkeys(k[0] for k in runs))

    ref = {}
    unstable = set()
    for (label, _), shots in hashes.items():
        if label != a.ref:
            continue
        for path, md5 in shots.items():
            if path in ref and ref[path] != md5:
                unstable.add(path)
            ref.setdefault(path, md5)
    print(f"reference '{a.ref}': {len(ref)} dumps, {len(unstable)} unstable between its own runs")
    for p in sorted(unstable):
        print(f"  unstable: {p}")

    for label in labels:
        keys = [k for k in runs if k[0] == label]
        rcs = collections.Counter(runs[k]["rc"] for k in keys)
        bad_runs = []
        diffs = collections.Counter()
        peaks, overlapped, totals, counts = [], [], [], []
        for k in keys:
            shots = hashes.get(k, {})
            wrong = [p for p, md5 in shots.items() if p in ref and p not in unstable and md5 != ref[p]]
            missing = [p for p in ref if p not in shots]
            for p in wrong:
                diffs[p] += 1
            if runs[k]["rc"] != 0 or wrong or missing:
                bad_runs.append((k[1], runs[k]["rc"], len(wrong), len(missing)))
            log = d / "logs" / f"{label}.{k[1]}.log.gz"
            if log.exists():
                iv = compiles(log)
                pk, hit = overlap(iv)
                peaks.append(pk)
                overlapped.append(hit)
                totals.append(sum(e - s for s, e in iv) / 1000)
                counts.append(len(iv))
        secs = [runs[k]["secs"] for k in keys]
        print(f"\n{label}: {len(keys)} runs, exit codes {dict(rcs)}, {statistics.mean(secs):.0f} s a run "
              f"({min(secs)}-{max(secs)}), {max(runs[k]['temp'] for k in keys):.1f} C max")
        if counts:
            print(f"  pipelines compiled a run: {statistics.mean(counts):.0f} ({min(counts)}-{max(counts)}), "
                  f"{statistics.mean(totals):.1f} s of compile time; most in flight at once: "
                  f"{statistics.median(peaks):.0f} (max {max(peaks)}); overlapped another compile: "
                  f"{sum(overlapped)} of {sum(counts)} ({100 * sum(overlapped) / sum(counts):.0f} %)")
        if label == a.ref:
            continue
        print(f"  runs that went wrong: {len(bad_runs)} of {len(keys)}")
        for run, rc, nw, nm in bad_runs:
            print(f"    run {run}: exit {rc}, {nw} screenshots differ from {a.ref}, {nm} missing")
        for p, n in diffs.most_common():
            print(f"    {n}x {p}")


if __name__ == "__main__":
    main()
