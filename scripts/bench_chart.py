#!/usr/bin/env python3
"""Render hyperfine benchmark results as bar charts.

Reads a hyperfine JSON export (schema v2: ``results[].measurements[]``)
from the file named on the command line and prints two charts, smallest
first: mean wall time (speed) and mean peak resident memory. Bars use a
linear scale sized to the terminal width and are coloured green/yellow/red
by relative position on a TTY unless NO_COLOR is set.

Used by the root justfile's ``bench`` recipe; the recipe skips the charts
(with a warning) when python3 is unavailable.
"""

import json
import os
import shutil
import statistics
import sys


def fmt_ms(sec: float) -> str:
    return f"{sec * 1000:.1f} ms" if sec < 1 else f"{sec:.2f} s"


def fmt_mem(nbytes: float) -> str:
    kb = nbytes / 1024.0
    if kb < 1024:
        return f"{kb:.0f} KiB"
    if kb < 1024 * 1024:
        return f"{kb / 1024:.1f} MiB"
    return f"{kb / 1024 / 1024:.2f} GiB"


def chart(data, title, key, fmt, color):
    rows = []
    for r in data["results"]:
        vals = [m[key]["value"] for m in r["measurements"]
                if m.get(key) and m[key].get("value") is not None]
        if not vals:
            continue
        label = r["command"].removesuffix(" -n 100").removeprefix("psmem_")
        sd = statistics.stdev(vals) if len(vals) > 1 else 0.0
        rows.append((label, statistics.mean(vals), sd))
    if not rows:
        print(f"\n{title}: no data")
        return
    rows.sort(key=lambda row: row[1])
    labels = [f"{fmt(mean)} ± {fmt(sd)}" for _, mean, sd in rows]
    name_w = max(len(label) for label, _, _ in rows)
    value_w = max(len(text) for text in labels)
    cols = int(os.environ.get("COLUMNS") or shutil.get_terminal_size().columns)
    bar_max = max(10, min(60, cols - name_w - value_w - 4))
    best, worst = rows[0][1], rows[-1][1]
    print(f"\n{title} — smallest first (bar = mean, linear scale)")
    for (label, mean, sd), text in zip(rows, labels):
        plain = "█" * max(1, round(mean / worst * bar_max))
        bar = plain
        if color and worst > best:
            t = (mean - best) / (worst - best)
            bar = ("\x1b[32m" if t < 0.34 else "\x1b[33m" if t < 0.67 else "\x1b[31m") + plain + "\x1b[0m"
        print(f"{label:<{name_w}} {bar}{' ' * (bar_max - len(plain))} {text}")


def main() -> int:
    with open(sys.argv[1]) as f:
        data = json.load(f)
    color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    chart(data, "bench results — mean wall time (speed)", "time_wall_clock", fmt_ms, color)
    chart(data, "bench results — mean peak memory", "memory_peak_resident", fmt_mem, color)
    return 0


if __name__ == "__main__":
    sys.exit(main())
