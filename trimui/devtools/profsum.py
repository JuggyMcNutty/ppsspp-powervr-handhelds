#!/usr/bin/env python3
"""Per-thread, per-category mean ms per frame from a --profile-log file.

Threads are listed in log order. The log repeats "(unnamed)" as a key, so it's parsed with duplicate
keys kept. Frames before --since seconds (state load, first JIT and pipeline compiles) are skipped.

  profsum.py LOG [--since 6] [--json]
"""
import argparse
import json
import statistics


def summarize(path, since):
    totals = {}
    frame_ms = []
    try:
        with open(path) as f:
            lines = f.readlines()
    except OSError as e:
        raise SystemExit(f"profsum: {e}") from e
    for line in lines:
        if not line.startswith('{"f"'):
            continue
        try:
            d = dict(json.loads(line, object_pairs_hook=lambda p: p))
        except ValueError:
            continue  # a truncated last line
        if d["t"] < since:
            continue
        frame_ms.append(d["ms"])
        for i, (name, cats) in enumerate(d["th"]):
            per = totals.setdefault(i, {"name": name, "cats": {}})["cats"]
            for cat, (ms, _count) in cats:
                per[cat] = per.get(cat, 0.0) + ms
    n = len(frame_ms)
    if n < 2:
        return None
    q = statistics.quantiles(frame_ms, n=100)
    threads = []
    for i in sorted(totals):
        cats = {c: t / n for c, t in totals[i]["cats"].items()}
        threads.append({"index": i, "name": totals[i]["name"], "ms": sum(cats.values()), "cats": cats})
    return {"frames": n, "median": statistics.median(frame_ms), "p95": q[94], "p99": q[98], "threads": threads}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("log")
    ap.add_argument("--since", type=float, default=6.0)
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    s = summarize(a.log, a.since)
    if s is None:
        print("not enough frames")
        return
    if a.json:
        print(json.dumps(s))
        return
    print(f"{s['frames']} frames after {a.since}s: frame ms median {s['median']:.1f} "
          f"p95 {s['p95']:.1f} p99 {s['p99']:.1f}")
    for t in s["threads"]:
        top = sorted(t["cats"].items(), key=lambda kv: -kv[1])
        print(f"thread {t['index']} {t['name']}: {t['ms']:.1f} ms/frame: "
              + ", ".join(f"{c} {v:.2f}" for c, v in top if v >= 0.05))


if __name__ == "__main__":
    main()
