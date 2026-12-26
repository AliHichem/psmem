#!/usr/bin/env python3
"""Render hyperfine benchmark results as one grouped bar diagram.

Reads a hyperfine JSON export (schema v2: ``results[].measurements[]``)
from the file named on the command line and prints a single horizontal
diagram: one group per implementation (ordered by CPU time, fastest
first), each group with two adjacent thin bars — CPU (mean wall time, orange)
on top and memory (mean peak RSS, light green) directly below, no gap
between them or between groups (groups are consecutive lines, like the
title and legend lines above them; one blank line follows the legend).

Each metric is scaled to its own worst value (a full-width bar means
slowest for CPU, heaviest for memory), so bar lengths compare within a
metric only; the mean printed to the left of each bar (right-aligned in
a column, so all bars start at the same x) carries the actual number.
Name and values alternate between regular white and light gray per
implementation group. Every line is capped to the terminal width
at print time. Colours are emitted on a TTY unless NO_COLOR is set.

Used by the root justfile's ``bench`` recipe; the recipe skips the chart
(with a warning) when python3 is unavailable.
"""

import json
import os
import shutil
import statistics
import sys

CPU_COLOR = 208    # orange
MEM_COLOR = 157    # light green


def colored(code: int, text: str, color: bool) -> str:
    return f"\x1b[38;5;{code}m{text}\x1b[0m" if color else text


def fmt_ms(sec: float) -> str:
    return f"{sec * 1000:.1f} ms" if sec < 1 else f"{sec:.2f} s"


def fmt_mem(nbytes: float) -> str:
    kb = nbytes / 1024.0
    if kb < 1024:
        return f"{kb:.0f} KiB"
    if kb < 1024 * 1024:
        return f"{kb / 1024:.1f} MiB"
    return f"{kb / 1024 / 1024:.2f} GiB"


def metric(data, key):
    """label -> mean for one hyperfine measurement key."""
    out = {}
    for r in data["results"]:
        vals = [m[key]["value"] for m in r["measurements"]
                if m.get(key) and m[key].get("value") is not None]
        if not vals:
            continue
        label = r["command"].removesuffix(" -n 100").removeprefix("psmem_")
        out[label] = statistics.mean(vals)
    return out


GRAY = 245  # light gray for the value column


def bar(mean, worst, bar_max, code, color):
    # U+25AC BLACK RECTANGLE renders mid-height in the cell: thin bars,
    # unlike U+2588 FULL BLOCK which fills the whole line height.
    plain = "▬" * max(1, round(mean / worst * bar_max))
    return colored(code, plain, color)


def main() -> int:
    with open(sys.argv[1]) as f:
        data = json.load(f)
    color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    cols = int(os.environ.get("COLUMNS") or shutil.get_terminal_size().columns)

    cpu = metric(data, "time_wall_clock")
    mem = metric(data, "memory_peak_resident")
    labels = sorted(set(cpu) | set(mem), key=lambda l: cpu.get(l, float("inf")))
    if not labels:
        print("\nbench results: no data")
        return 0

    texts = {}
    for label in labels:
        texts[label] = []
        if label in cpu:
            mean = cpu[label]
            texts[label].append((CPU_COLOR, fmt_ms(mean), mean))
        if label in mem:
            mean = mem[label]
            texts[label].append((MEM_COLOR, fmt_mem(mean), mean))
    name_w = max(len(label) for label in labels)
    value_w = max(len(text) for row in texts.values() for _, text, _ in row)
    bar_max = max(10, min(50, cols - name_w - value_w - 4))
    worst_cpu = max(cpu.values(), default=1)
    worst_mem = max(mem.values(), default=1)

    print("\nbench results — cpu vs memory (bars scaled per metric)")
    indent = " " * (name_w + 1 + value_w + 1)
    print(f"{indent}{colored(CPU_COLOR, '▬▬▬', color)} cpu (mean wall time)   "
          f"{colored(MEM_COLOR, '▬▬▬', color)} memory (mean peak)")
    print()
    for gi, label in enumerate(labels):
        dim = color and gi % 2 == 1
        for j, (code, text, mean) in enumerate(texts[label]):
            worst = worst_cpu if code == CPU_COLOR else worst_mem
            raw_name = f"{label:<{name_w}}" if j == 0 else " " * name_w
            name = colored(GRAY, raw_name, dim) if j == 0 else raw_name
            value = colored(GRAY, text.rjust(value_w), dim)
            print(f"{name} {value} {bar(mean, worst, bar_max, code, color)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
