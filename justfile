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
    total=$#
    rc=0
    hyperfine -N --warmup 5 --export-json "$bench_json" "$@" >"$bench_log" 2>&1 &
    hf_pid=$!
    if [ -t 2 ]; then
        start=$(date +%s)
        tick=0
        while kill -0 "$hf_pid" 2>/dev/null; do
            started=$(grep -c '^Benchmark ' "$bench_log" || true)
            current=$(grep '^Benchmark ' "$bench_log" | tail -n 1 | sed 's/^Benchmark [0-9]*: //;s/ (.*$//' || true)
            done_n=$((started > 0 ? started - 1 : 0))
            filled=$((done_n * 20 / total))
            bar=""
            empty=""
            i=0
            while [ "$i" -lt "$filled" ]; do bar="$bar█"; i=$((i + 1)); done
            i=0
            while [ "$i" -lt $((20 - filled)) ]; do empty="$empty░"; i=$((i + 1)); done
            case $((tick % 4)) in
                0) spin='⠋' ;;
                1) spin='⠙' ;;
                2) spin='⠹' ;;
                *) spin='⠸' ;;
            esac
            elapsed=$(( $(date +%s) - start ))
            printf '\r%s bench [%s%s] %s/%s %s (%ss)   ' "$spin" "$bar" "$empty" "$done_n" "$total" "$current" "$elapsed" >&2
            tick=$((tick + 1))
            sleep 0.2
        done
        printf '\r\033[K' >&2
    fi
    wait "$hf_pid" || rc=$?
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

# Run an implementation; prompts when no name is given (`just run zig`).
# Extra arguments go to the implementation (`just run rust --tui`).
run impl="" *args:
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
        echo "  10) asm"
        echo "  11) cpp"
        echo "  12) fortran"
        echo "  13) ada"
        printf 'Choose [1-13]: '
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
        10|asm) impl=asm ;;
        11|cpp) impl=cpp ;;
        12|fortran) impl=fortran ;;
        13|ada) impl=ada ;;
        *) echo "invalid choice: $choice" >&2; exit 1 ;;
    esac
    exec just --justfile "implementations/$impl/justfile" --working-directory "implementations/$impl" run {{args}}
