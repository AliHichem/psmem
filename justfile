# Choose an implementation, then run its justfile's `run` recipe.

# Prompt for an implementation and run it
run:
    #!/usr/bin/env sh
    set -eu
    echo "Implementations:"
    echo "  1) go"
    echo "  2) rust"
    printf 'Choose [1-2]: '
    read -r choice
    case "$choice" in
        1|go) impl=go ;;
        2|rust) impl=rust ;;
        *) echo "invalid choice: $choice" >&2; exit 1 ;;
    esac
    exec just --justfile "implementations/$impl/justfile" --working-directory "implementations/$impl" run
