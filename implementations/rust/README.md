# psmem_rust

> [WARN] **Vibe-coded project.** Written in a flow state with AI assistance. Not recommended for people who are sensitive to AI-generated code, or who expect every line to have been hand-typed by a human at 2 a.m.

`psmem_rust` reports how much memory each program uses on Linux, grouped by program name, in the spirit of [`ps_mem`](https://github.com/pixelb/ps_mem). It reads the proportional set size (PSS) from `/proc`, so shared libraries are split fairly between the processes that use them, and it draws the result as a table you can actually read.

It is a Rust port of [`psmem_go`](../go). The output and JSON schema are meant to match, so the two can be diffed against each other.

![psmem_rust output](docs/screenshot.png)

## Features

- Per-program totals: process count, memory in human units, a share bar scaled to the largest program, and a percentage.
- Colors by share: green below 10%, yellow from 10% to 25%, red above 25%.
- Read-only. No network access, no `std::process::Command`. Only `/proc` and the terminal size are read.
- Plain output when stdout is not a terminal or `NO_COLOR` is set, so it works in pipes and scripts.
- `--json` output for scripting.

## Build from source

Requirements: Linux and a stable Rust toolchain (edition 2024, Rust 1.85 or newer).

Install with the repository installer, which places `psmem_rust` in `~/.local/bin`:

```sh
../../install.sh install rust
```

Or build the binary without installing:

```sh
cargo build --release
./target/release/psmem_rust
```

Run the checks:

```sh
cargo test
cargo clippy --all-targets -- -D warnings
```

## Usage

```sh
psmem_rust                  # top 50 programs as a table
psmem_rust -n 0             # every program
psmem_rust -p fire          # only names containing "fire" (case-insensitive)
psmem_rust --json -n 5      # JSON for scripts
NO_COLOR=1 psmem_rust       # plain output, no color
```

### Flags

| Flag     | Default | Meaning |
|----------|---------|---------|
| `-n N`   | `50`    | Show the top N programs. `0` shows all. |
| `-p NAME`| none    | Keep only programs whose name contains `NAME`. |
| `--json` | off     | Print JSON instead of a table. |

### JSON schema

```json
{
  "total_kb": 32702720,
  "used_kb": 467168,
  "program_count": 3,
  "skipped": 0,
  "programs": [
    { "name": "omp", "procs": 1, "pss_kb": 464477, "share_percent": 99.42 }
  ]
}
```

`program_count` counts all programs that match the filter, not only the rows shown with `-n`. `programs` is `[]` when nothing matches.

### Permissions

psmem_rust reads `/proc/<pid>/smaps_rollup`, which the kernel only exposes for processes you own. Other users' processes are skipped, and psmem_rust prints a note with the count. Run `sudo psmem_rust` for a complete picture.

## Project layout

```
src/main.rs         CLI flags, output selection, wiring
src/parse.rs        pure parsers for /proc text formats (tested)
src/collect.rs      /proc scanning and per-program aggregation (tested)
src/json.rs         JSON output with the psmem schema (tested)
src/render.rs       comfy-table rendering, bars, colors, units (tested)
src/term.rs         terminal width via TIOCGWINSZ
docs/screenshot.png screenshot used above
```

## License

No license has been chosen yet.
