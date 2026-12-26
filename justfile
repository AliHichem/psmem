# Choose an implementation, then run its justfile's `run` recipe.

# Prompt for an implementation and run it
run:
    #!/usr/bin/env sh
    set -eu
    echo "Implementations:"
    echo "  1) go"
    echo "  2) rust"
    echo "  3) zig"
    echo "  4) blood"
    printf 'Choose [1-4]: '
    read -r choice
    case "$choice" in
        1|go) impl=go ;;
        2|rust) impl=rust ;;
        3|zig) impl=zig ;;
        4|blood) impl=blood ;;
        *) echo "invalid choice: $choice" >&2; exit 1 ;;
    esac
    exec just --justfile "implementations/$impl/justfile" --working-directory "implementations/$impl" run
