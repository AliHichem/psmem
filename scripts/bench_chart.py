#!/usr/bin/env python3
"""Render hyperfine benchmark results as bar charts.

Reads a hyperfine JSON export (schema v2: ``results[].measurements[]``)
from the file named on the command line.

Layout: mean wall time (speed) as horizontal bars on the left and mean
peak resident memory as a vertical-column chart on the right, side by
side when the terminal is wide enough, stacked otherwise. Bars use a
linear scale, are separated by a blank line (horizontal chart), and each
implementation keeps its own colour in both charts on a TTY unless
NO_COLOR is set. The vertical chart labels means only (short form on top
of each column); stddev is shown in the horizontal chart.

Used by the root justfile's ``bench`` recipe; the recipe skips the charts
(with a warning) when python3 is unavailable.
"""

import json
import os
import re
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

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
VERT_COL_W = 6  # width of one column in the vertical chart
VERT_BAR_W = 3
VERT_MAX_H = 10


def impl_color(label: str) -> str:
    code = PALETTE.get(label)
    if code is None:
        codes = list(PALETTE.values())
        code = codes[sum(label.encode()) % len(codes)]
    return f"\x1b[38;5;{code}m"


def colored(label: str, text: str, color: bool) -> str:
    return impl_color(label) + text + "\x1b[0m" if color else text


def visible_len(s: str) -> int:
    return len(ANSI_RE.sub("", s))


def fmt_ms(sec: float) -> str:
    return f"{sec * 1000:.1f} ms" if sec < 1 else f"{sec:.2f} s"


def fmt_mem(nbytes: float) -> str:
    kb = nbytes / 1024.0
    if kb < 1024:
        return f"{kb:.0f} KiB"
    if kb < 1024 * 1024:
        return f"{kb / 1024:.1f} MiB"
    return f"{kb / 1024 / 1024:.2f} GiB"


def fmt_mem_short(nbytes: float) -> str:
    kb = nbytes / 1024.0
    if kb < 1024:
        return f"{kb:.0f}K"
    if kb < 1024 * 1024:
        return f"{kb / 1024:.1f}M"
    return f"{kb / 1024 / 1024:.2f}G"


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


def horizontal_panel(title, rows, fmt, color, panel_width):
    if not rows:
        return [f"{title}: no data"]
    labels = [f"{fmt(mean)} ± {fmt(sd)}" for _, mean, sd in rows]
    name_w = max(len(label) for label, _, _ in rows)
    value_w = max(len(text) for text in labels)
    bar_max = max(10, min(70, panel_width - name_w - value_w - 4))
    worst = rows[-1][1]
    lines = [f"{title} — smallest first (bar = mean, linear scale)"]
    for i, ((label, mean, sd), text) in enumerate(zip(rows, labels)):
        if i > 0:
            lines.append("")
        plain = "█" * max(1, round(mean / worst * bar_max))
        bar = colored(label, plain, color)
        lines.append(f"{label:<{name_w}} {bar}{' ' * (bar_max - len(plain))} {text}")
    return lines


def vertical_panel(title, rows, color):
    if not rows:
        return [f"{title}: no data"]
    worst = rows[-1][1]
    lines = [f"{title} — smallest first (mean only, linear scale)"]
    lines.append(" ".join(f"{fmt_mem_short(mean):^{VERT_COL_W}}" for _, mean, _ in rows))
    heights = [max(1, round(mean / worst * VERT_MAX_H)) for _, mean, _ in rows]
    for level in range(VERT_MAX_H, 0, -1):
        cells = []
        for (label, _, _), h in zip(rows, heights):
            cell = "█" * VERT_BAR_W if level <= h else ""
            pad = (VERT_COL_W - VERT_BAR_W) // 2
            cells.append(" " * pad + colored(label, cell, color) if cell else " " * VERT_COL_W)
        lines.append(" ".join(cells).rstrip())
    lines.append(" ".join("─" * VERT_COL_W for _ in rows))
    name_max = max(len(label) for label, _, _ in rows)
    for k in range(name_max):
        cells = []
        for label, _, _ in rows:
            ch = label[k] if k < len(label) else ""
            cells.append(f"{ch:^{VERT_COL_W}}")
        lines.append(" ".join(cells).rstrip())
    return lines


def main() -> int:
    with open(sys.argv[1]) as f:
        data = json.load(f)
    color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    cols = int(os.environ.get("COLUMNS") or shutil.get_terminal_size().columns)

    speed_rows = collect(data, "time_wall_clock")
    mem_rows = collect(data, "memory_peak_resident")
    right_w = len(mem_rows) * VERT_COL_W - 1 if mem_rows else 0
    side_by_side = cols >= right_w + 40

    speed_w = cols - right_w - 2 if side_by_side else cols
    left = horizontal_panel(
        "bench results — mean wall time (speed)", speed_rows, fmt_ms, color, speed_w)
    right = vertical_panel(
        "bench results — mean peak memory (vertical)", mem_rows, color)

    if side_by_side:
        left_w = max(visible_len(line) for line in left)
        for i in range(max(len(left), len(right))):
            l = left[i] if i < len(left) else ""
            r = right[i] if i < len(right) else ""
            print(l + " " * (left_w - visible_len(l)) + "  " + r)
    else:
        for line in left:
            print(line)
        print()
        for line in right:
            print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
