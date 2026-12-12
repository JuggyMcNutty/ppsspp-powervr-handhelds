#!/usr/bin/env python3
"""Resolve the "Outside JIT code" lines of a --jit-profile report to functions, summed per function.

The device binary is stripped and PIE, so the profiler prints NAME+0xOFFSET; this resolves those offsets
with addr2line against the unstripped build (dist/.../PPSSPPHeadless.debug), and libc/libpthread ones
against the sysroot's copies where they have symbols.

  jitprof_symbolize.py REPORT DEBUG_BINARY [--sysroot DIR] [--report N] [--top 40]
"""
import argparse
import collections
import os
import re
import subprocess
from pathlib import Path

LINE = re.compile(r"^\s+([0-9.]+)% (\S+?)\+0x([0-9a-f]+)$")
NAMED = re.compile(r"^\s+([0-9.]+)% (.+)$")


def resolve(binary, offsets, addr2line):
    if not offsets:
        return {}
    try:
        out = subprocess.run([addr2line, "-f", "-C", "-e", str(binary)] + [hex(o) for o in offsets],
                             capture_output=True, text=True, check=True).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError) as e:
        raise SystemExit(f"jitprof_symbolize: addr2line on {binary}: {e}") from e
    return {o: out[2 * i] for i, o in enumerate(offsets)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("report")
    ap.add_argument("debug_binary")
    ap.add_argument("--sysroot", default=os.environ.get("TRIMUI_CACHE", str(Path(__file__).resolve().parents[1] / "work/.cache")) + "/sysroot")
    ap.add_argument("--addr2line", default="aarch64-linux-addr2line")
    ap.add_argument("--report-index", type=int, default=1, help="which JIT profile in the file (1-based)")
    ap.add_argument("--top", type=int, default=40)
    a = ap.parse_args()

    try:
        text = Path(a.report).read_text()
    except OSError as e:
        raise SystemExit(f"jitprof_symbolize: {e}") from e
    reports = text.split("JIT profile:")[1:]
    if not reports:
        raise SystemExit("no JIT profile in the report")
    rep = reports[a.report_index - 1]
    head = rep.splitlines()[0:3]
    section = rep.split("Outside JIT code:\n", 1)[1].split("\nBlocks:", 1)[0]
    print("JIT profile:" + "\n".join(head))

    by_module = collections.defaultdict(list)
    named: dict[str, float] = collections.defaultdict(float)
    for ln in section.splitlines():
        m = LINE.match(ln)
        if m:
            by_module[m.group(2)].append((float(m.group(1)), int(m.group(3), 16)))
            continue
        m = NAMED.match(ln)
        if m:
            named[m.group(2)] += float(m.group(1))

    funcs: dict[str, float] = collections.defaultdict(float, named)
    for module, items in by_module.items():
        if module.startswith(("lib", "ld-")):
            cand = list(Path(a.sysroot).rglob(module))
            binary = cand[0] if cand else None
        else:
            binary = Path(a.debug_binary)
        if binary is None:
            for pct, off in items:
                funcs[f"{module}+{off:#x}"] += pct
            continue
        names = resolve(binary, sorted({off for _, off in items}), a.addr2line)
        for pct, off in items:
            name = names.get(off, "??")
            funcs[f"{name} [{module}]" if name == "??" or module.startswith(("lib", "ld-")) else name] += pct

    total = sum(funcs.values())
    print(f"\nOutside JIT code, by function ({total:.1f}% of samples listed):")
    for name, pct in sorted(funcs.items(), key=lambda kv: -kv[1])[:a.top]:
        print(f"  {pct:5.1f}% {name[:150]}")

    if "Host chains" in rep:
        chains(rep, a)


def chains(rep, a):
    """PPSSPP_JIT_PROFILE_CHAINS=1 reports: time per function including callees (anywhere in the sampled
    frame-pointer chain), and library samples charged to their first caller in the executable."""
    nsamples = int(re.match(r"\s*(\d+) samples", rep).group(1))
    m = re.search(r"Host chains \(executable base ([0-9a-f]+)\):\n", rep)
    if not m:
        print("\n(no executable base in the chains header)")
        return
    base = int(m.group(1), 16)
    body = rep[m.end():].split("\nBlocks:", 1)[0]
    rows = []
    for ln in body.splitlines():
        parts = ln.split()
        if len(parts) >= 2:
            rows.append((int(parts[0]), [int(x, 16) for x in parts[1:]]))

    def ours(x):
        return base <= x < base + (1 << 30)

    names = resolve(Path(a.debug_binary), sorted({x - base for _, ch in rows for x in ch if ours(x)}), a.addr2line)

    def name(x):
        return names.get(x - base, "??") if ours(x) else "(library)"

    inclusive: dict[str, int] = collections.defaultdict(int)
    lib_callers: dict[str, int] = collections.defaultdict(int)
    for count, ch in rows:
        for n in {name(x) for x in ch}:
            inclusive[n] += count
        if not ours(ch[0]):
            lib_callers[next((name(x) for x in ch[1:] if ours(x)), "??")] += count
    chained = sum(c for c, _ in rows)
    print(f"\nInclusive time by function, % of all {nsamples} samples ({100.0 * chained / nsamples:.1f}% have chains):")
    for n, c in sorted(inclusive.items(), key=lambda kv: -kv[1])[:a.top]:
        print(f"  {100.0 * c / nsamples:5.1f}% {n[:150]}")
    print("\nLibrary samples by their first caller in the executable:")
    for n, c in sorted(lib_callers.items(), key=lambda kv: -kv[1])[:20]:
        print(f"  {100.0 * c / nsamples:5.1f}% {n[:150]}")


if __name__ == "__main__":
    main()
