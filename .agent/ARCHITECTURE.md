# Architecture

## Layout

```
psmem                       launcher (sh)
install.sh                  installer (sh)
justfile                    `just run [impl] [args...]` (builds the impl's local dev binary and forwards args), `just bench` (hyperfine over installed `psmem_*` on PATH + bar charts via scripts/bench_chart.py)
scripts/bench_chart.py      renders `just bench` speed/memory charts from hyperfine JSON (python3 stdlib)
AGENTS.md                   repo rules (CLAUDE.md → AGENTS.md)
.agent/                     ROUTING.md, ARCHITECTURE.md
README.md, CHANGELOG.md     user docs; Keep a Changelog
docs/screenshot.webp        README screenshot
docs/bench.webp             README benchmark image
implementations/<impl>/     AGENTS.md, justfile, .gitignore, sources and tests
```

## Data flow (all impls)

```
/proc/<pid>/comm            ┐
/proc/<pid>/smaps_rollup    ├─ scan (per pid, read to EOF)
/proc/meminfo               ┘
        │
per-program aggregation (name → procs, PSS sum, skipped count)
        │
filter (-p) → top N (-n; ≤0 = all) → share %
        │
  table (render)  |  JSON (json)
```

Parsers are pure and tested; I/O is at the scan edge and the terminal check. Nim caps reads at 64 KiB per pid file and 1 MiB for meminfo; over cap = unreadable.

## Launcher `psmem`

- `PSMEM_VERSION=0.8.0` literal in the script. No VERSION file: the installed copy cannot read repo files.
- Finds its dir with `readlink -f "$0"`, execs `$self_dir/psmem_<name>`. Impls found by globbing `psmem_*`; no hardcoded list.
- Default in `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/impl` (one line). Missing or invalid config, or absent binary: dies, no fallback.
- Name validation `[a-z0-9]+` (rejects `../x`).
- First-argument commands only:
  - `impl`: prints `default:` and `installed:`.
  - `impl NAME`: validates, checks the binary exists, writes config.
  - `--version`: `psmem 0.2.0`, then `implementation: <name> (<impl --version>)`.
  - `-h` / `--help`: version block, impl `--help` (stderr merged), launcher usage.
- Anything else: `exec` the default impl with the same args.
- `sudo` changes `HOME`, so config is not found. Use `sudo ~/.local/bin/psmem_go`-style calls.

## Installer `install.sh`

- Usage: `install.sh [install|uninstall] [go|rust|zig|nim|blood|c|odin|d|mojo|asm|cpp|fortran|ada|all ...]`. Selections normalized to `IMPLS` order, deduplicated. `IMPLS="go rust zig nim blood c odin d mojo asm cpp fortran ada"` is hardcoded.
- No args: prompts, needs a TTY. A prompt appears only when its part is missing.
- Presentation is shell-only, by design: the installer is the bootstrap, so it must not require Go or Rust (or any impl toolchain) to install the others. On a TTY it prints a header, annotates menu options with build-tool availability and installed state, and colours status lines (gated on stderr being a TTY; `NO_COLOR` disables). Piped runs stay plain. Per-impl build output is captured to a temp log shown only on failure.
- Prompts: on a TTY, `choose_raw` puts the terminal in raw mode (`stty -echo -icanon`, saved and restored on exit/abort via trap) and redraws in place — arrow keys/`jk`, Enter, digit shortcuts, `q`/Ctrl-C abort (exit 130). The implementation prompt is multi-select (`space` toggles, `a` all/none, a first `[all]` row that toggles or — on Enter — confirms everything; empty confirm flags the hint). Without raw mode (`TERM=dumb`, missing `stty`/`dd`/`od`, or no TTY) it falls back to numbered prompts, where the implementation menu is single-choice with `all`.
- Install prefix `PREFIX`, default `$HOME/.local`; binaries to `$PREFIX/bin`. No sudo.
- `preflight()` runs before any build: maps each impl to its tool, lists every missing one, exits 1 before creating `$bindir`. The installer never installs compilers.
- `pick_default`: keep config default if installed; else prompt on a TTY when several are installed, else first in `IMPLS`. Always writes config.
- Uninstall: removes selected binaries. If none remain, also removes `$bindir/psmem`, config, and the config dir when empty. Otherwise re-runs `pick_default`.
- Installs the launcher as `$bindir/psmem`; warns when `$bindir` is not on `PATH`.

| Impl | Tool | Minimum | Build |
|---|---|---|---|
| go | `go` | 1.27.5 (`go.mod`) | `go build -C "$repo/implementations/go" -trimpath -o "$bindir/psmem_go" .` |
| rust | `cargo` | 1.85, edition 2024 | `cargo build --release --locked --manifest-path …/rust/Cargo.toml`, then `install -m 755` of `target/release/psmem_rust` |
| zig | `zig` | 0.17.1 (`build.zig.zon`) | `zig build -Doptimize=ReleaseSafe --prefix "$PREFIX"` |
| nim | `nim` | 2.0 (developed on 2.4.4) | `nim c -d:release --threads:on --hints:off --nimcache:build/nimcache --out:"$bindir/psmem_nim" src/main.nim` |
| blood | `blood` | toolchain 0.0.23 (pre-alpha) | `blood build --release --opt 3 -o "$bindir/psmem_blood"` |
| c | `cc` | C11 (developed on GCC 16.2) | `cc -O2 -std=c11 -o "$bindir/psmem_c" …/c/src/main.c …/src/parse.c …/src/format.c -lm` |
| odin | `odin` | dev-2026-12a (rolling nightly tags) | `(cd …/odin && odin build . -out:"$bindir/psmem_odin" -o:speed)` |
| d | `ldc2` | 1.43.0 (developed on) | `ldc2 -O -of=…/d/build/psmem_d …/d/main.d`, then `install -m 755` (ldc2 drops a `.o` next to `-of=`) |
| mojo | `mojo` | 1.3.0 | `(cd …/mojo && mojo build main.mojo -o "$bindir/psmem_mojo")` |
| asm | `cc` | GNU as, x86-64 only (`preflight` checks `uname -m`) | `(cd …/asm/src && cc -O2 -pthread -o "$bindir/psmem_asm" ./*.s -lm)` |
| cpp | `c++` | C++17 (developed on GCC 16.2) | `c++ -O2 -std=c++17 -Wall -Wextra -pthread -o "$bindir/psmem_cpp" …/cpp/src/main.cpp …/src/parse.cpp …/src/format.cpp` |
| fortran | `gfortran` | Fortran 2008 (developed on GCC 16.2) | subshell: `gfortran -O2 -std=f2008 -pthread -J <mktemp> -o "$bindir/psmem_fortran"` over `src/psmem_{libc,parse,format,report,scan,render,args}.f90` then `psmem.f90`; temp dir removed by trap |
| ada | `gnatmake` | Ada 2022 (developed on GNAT 16.2) | subshell: `cd …/ada && gnatmake -O2 -gnat2022 -gnatwa -gnatyg -aIsrc -D <mktemp> -o "$bindir/psmem_ada" main.adb` |

Adding an impl: add to `IMPLS`, add a `preflight()` case and a `build()` case, add to the impl menu (`choose "Implementation" go rust zig nim blood c odin d mojo asm cpp fortran ada all`), update the root table and README. The launcher needs no change.

## Shared contract

- Same flags and defaults (`-n` 50, `-p`, `--json`, `--version`). Deviations are in each impl's `AGENTS.md`. Current Rust-only deviations: `-t`/`--tui`/`-tui` prototype (alternate-screen table, `q` quits, `/` searches by name, `t` shows the process tree, requires a TTY), `--sort` presentation order, and a user config file at `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/config.toml` supplying defaults for `refresh_interval_secs`, `top_n`, `filter`, and `sort` in every mode (CLI flags override; other impls ignore the file). Top-N selection is always by memory; `sort` only reorders the selected rows.
- Same table and JSON schema, so output can be diffed.
- Read-only: `/proc`, terminal size, and (Rust only) the user config file. No impl spawns processes.
