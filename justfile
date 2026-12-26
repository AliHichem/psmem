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
    bench_log=$(mktemp)
    trap 'rm -f "$bench_json" "$bench_log"' EXIT
    rc=0
    hyperfine -N --warmup 5 --export-json "$bench_json" "$@" >"$bench_log" 2>&1 || rc=$?
    if [ "$rc" -ne 0 ]; then
        cat "$bench_log" >&2
        exit "$rc"
    fi
    if [ "$rc" -eq 0 ] && [ -s "$bench_json" ]; then
        if command -v python3 >/dev/null 2>&1; then
            python3 scripts/bench_chart.py "$bench_json"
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
