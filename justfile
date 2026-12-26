# Choose an implementation, then run its justfile's `run` recipe.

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
