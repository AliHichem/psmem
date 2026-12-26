# Choose an implementation, then run its justfile's `run` recipe.

# Benchmark every installed implementation (psmem_* found on PATH) with hyperfine, then chart the results
bench:
    #!/usr/bin/env sh
    set -eu
    command -v hyperfine >/dev/null 2>&1 || { echo "bench: hyperfine not found on PATH" >&2; exit 1; }
    found=""
    oldIFS=$IFS
    IFS=:
    for dir in $PATH; do
        [ -n "$dir" ] || dir=.
        for f in "$dir"/psmem_*; do
            [ -x "$f" ] || continue
            name=${f##*/psmem_}
            case " $found " in
                *" $name "*) continue ;;
            esac
            found="$found $name"
        done
    done
    IFS=$oldIFS
    [ -n "$found" ] || { echo "bench: no installed psmem_* binaries found on PATH (run ./install.sh install all)" >&2; exit 1; }
    set --
    for name in $found; do
        set -- "$@" "psmem_$name -n 100"
    done
    echo "bench:$found"
    bench_json=$(mktemp)
    trap 'rm -f "$bench_json"' EXIT
    rc=0
    hyperfine -N --warmup 5 --export-json "$bench_json" "$@" || rc=$?
    if [ "$rc" -eq 0 ] && [ -s "$bench_json" ]; then
        if command -v python3 >/dev/null 2>&1; then
            python3 - "$bench_json" <<'PYEOF'
    import json, os, shutil, statistics, sys

    data = json.load(open(sys.argv[1]))
    rows = []
    for r in data["results"]:
        times = [m["time_wall_clock"]["value"] for m in r["measurements"]]
        if not times:
            continue
        label = r["command"].removesuffix(" -n 100").removeprefix("psmem_")
        sd = statistics.stdev(times) if len(times) > 1 else 0.0
        rows.append((label, statistics.mean(times), sd))
    rows.sort(key=lambda row: row[1])

    def fmt(sec):
        return f"{sec * 1000:.1f} ms" if sec < 1 else f"{sec:.2f} s"

    labels = [f"{fmt(mean)} ± {fmt(sd)}" for _, mean, sd in rows]
    name_w = max(len(label) for label, _, _ in rows)
    value_w = max(len(text) for text in labels)
    cols = int(os.environ.get("COLUMNS") or shutil.get_terminal_size().columns)
    bar_max = max(10, min(60, cols - name_w - value_w - 4))
    fastest, slowest = rows[0][1], rows[-1][1]
    color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    print(f"\nbench results — mean wall time, fastest first (bar = mean, linear scale)")
    for (label, mean, sd), text in zip(rows, labels):
        plain = "█" * max(1, round(mean / slowest * bar_max))
        bar = plain
        if color and slowest > fastest:
            t = (mean - fastest) / (slowest - fastest)
            bar = ("\x1b[32m" if t < 0.34 else "\x1b[33m" if t < 0.67 else "\x1b[31m") + plain + "\x1b[0m"
        print(f"{label:<{name_w}} {bar}{' ' * (bar_max - len(plain))} {text}")
    PYEOF
        else
            echo "bench: python3 not found on PATH; skipping chart" >&2
        fi
    fi
    exit "$rc"

# Run an implementation; prompts when no name is given (`just run zig`)
run impl="":
    #!/usr/bin/env sh
    set -eu
    choice="{{impl}}"
    if [ -z "$choice" ]; then
        echo "Implementations:"
        echo "  1) go"
        echo "  2) rust"
        echo "  3) zig"
        echo "  4) nim"
        echo "  5) blood"
        echo "  6) c"
        echo "  7) odin"
        echo "  8) d"
        echo "  9) mojo"
        printf 'Choose [1-9]: '
        read -r choice
    fi
    case "$choice" in
        1|go) impl=go ;;
        2|rust) impl=rust ;;
        3|zig) impl=zig ;;
        4|nim) impl=nim ;;
        5|blood) impl=blood ;;
        6|c) impl=c ;;
        7|odin) impl=odin ;;
        8|d) impl=d ;;
        9|mojo) impl=mojo ;;
        *) echo "invalid choice: $choice" >&2; exit 1 ;;
    esac
    exec just --justfile "implementations/$impl/justfile" --working-directory "implementations/$impl" run
