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
        printf 'Choose [1-5]: '
        read -r choice
    fi
    case "$choice" in
        1|go) impl=go ;;
        2|rust) impl=rust ;;
        3|zig) impl=zig ;;
        4|nim) impl=nim ;;
        5|blood) impl=blood ;;
        *) echo "invalid choice: $choice" >&2; exit 1 ;;
    esac
    exec just --justfile "implementations/$impl/justfile" --working-directory "implementations/$impl" run
