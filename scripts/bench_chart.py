#!/usr/bin/env python3
"""Render hyperfine benchmark results as bar charts.

Reads a hyperfine JSON export (schema v2: ``results[].measurements[]``)
from the file named on the command line and prints two charts, smallest
first: mean wall time (speed) and mean peak resident memory. Bars use a
linear scale sized to the terminal width, are separated by a blank line,
and each implementation keeps its own colour in both charts on a TTY
unless NO_COLOR is set.

Used by the root justfile's ``bench`` recipe; the recipe skips the charts
(with a warning) when python3 is unavailable.
"""

import json
import os
import shutil
import statistics
import sys


# 256-colour palette keyed by implementation, in install.sh IMPLS order.
# The same colour is used for an implementation in both charts so bars can
# be matched across them; unknown names fall back to a deterministic pick.
PALETTE = {
    "go": 45,
    "rust": 208,
    "zig": 220,
    "nim": 226,
    "blood": 88,
    "c": 27,
    "odin": 141,
    "d": 196,
    "mojo": 201,
}


def impl_color(label: str) -> str:
    code = PALETTE.get(label)
    if code is None:
        codes = list(PALETTE.values())
        code = codes[sum(label.encode()) % len(codes)]
    return f"\x1b[38;5;{code}m"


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
    worst = rows[-1][1]
    print(f"\n{title} — smallest first (bar = mean, linear scale)")
    for i, ((label, mean, sd), text) in enumerate(zip(rows, labels)):
        if i > 0:
            print()
        plain = "█" * max(1, round(mean / worst * bar_max))
        bar = impl_color(label) + plain + "\x1b[0m" if color else plain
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
