#!/usr/bin/env python3
"""Render hyperfine benchmark results as bar charts.

Reads a hyperfine JSON export (schema v2: ``results[].measurements[]``)
from the file named on the command line and prints two stacked
horizontal bar charts, smallest first: mean wall time (speed) and mean
peak resident memory, each labelled ``mean ± stddev``.

Layout notes: both charts are horizontal and stacked (not side by side,
no vertical columns) because fixed-width text panels wrap destructively
when the terminal is resized narrower than the printed lines, and
letter-stacked vertical labels are hard to read. Every line is capped
to the terminal width at print time. Bars use a linear scale, are
separated by a blank line, and each implementation keeps its own colour
in both charts on a TTY unless NO_COLOR is set.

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


def colored(label: str, text: str, color: bool) -> str:
    return impl_color(label) + text + "\x1b[0m" if color else text


def fmt_ms(sec: float) -> str:
    return f"{sec * 1000:.1f} ms" if sec < 1 else f"{sec:.2f} s"


def fmt_mem(nbytes: float) -> str:
    kb = nbytes / 1024.0
    if kb < 1024:
        return f"{kb:.0f} KiB"
    if kb < 1024 * 1024:
        return f"{kb / 1024:.1f} MiB"
    return f"{kb / 1024 / 1024:.2f} GiB"


def collect(data, key):
    """(label, mean, stddev) per benchmark for `key`, smallest first."""
    rows = []
    for r in data["results"]:
        vals = [m[key]["value"] for m in r["measurements"]
                if m.get(key) and m[key].get("value") is not None]
        if not vals:
            continue
        label = r["command"].removesuffix(" -n 100").removeprefix("psmem_")
        sd = statistics.stdev(vals) if len(vals) > 1 else 0.0
        rows.append((label, statistics.mean(vals), sd))
    rows.sort(key=lambda row: row[1])
    return rows


def chart(title, rows, fmt, color, cols):
    if not rows:
        print(f"\n{title}: no data")
        return
    labels = [f"{fmt(mean)} ± {fmt(sd)}" for _, mean, sd in rows]
    name_w = max(len(label) for label, _, _ in rows)
    value_w = max(len(text) for text in labels)
    bar_max = max(10, min(50, cols - name_w - value_w - 4))
    worst = rows[-1][1]
    print(f"\n{title} — smallest first")
    for i, ((label, mean, sd), text) in enumerate(zip(rows, labels)):
        if i > 0:
            print()
        plain = "█" * max(1, round(mean / worst * bar_max))
        bar = colored(label, plain, color)
        print(f"{label:<{name_w}} {bar}{' ' * (bar_max - len(plain))} {text}")


def main() -> int:
    with open(sys.argv[1]) as f:
        data = json.load(f)
    color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    cols = int(os.environ.get("COLUMNS") or shutil.get_terminal_size().columns)
    chart("bench results — speed (mean wall time)",
          collect(data, "time_wall_clock"), fmt_ms, color, cols)
    chart("bench results — memory (mean peak)",
          collect(data, "memory_peak_resident"), fmt_mem, color, cols)
    return 0


if __name__ == "__main__":
    sys.exit(main())
