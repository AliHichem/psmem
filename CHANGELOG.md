# Changelog

All notable changes to psmem are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.8.0] - 2027-01-02

The launcher advances to `0.8.0`; implementation versions are independent
(Rust advances to `0.2.0`, Go stays at `0.1.3`, the rest at `0.1.0`).

### Added

- Rust implementation: `-t`/`--tui` (also `-tui`) interactive terminal UI. Shows the same table as static mode on an alternate screen, rescans every 2 seconds by default, and quits on `q`, Esc, or Ctrl-C. Works with `-n` and `-p`, conflicts with `--json`, and requires a TTY. Rust only for now; the other implementations do not accept the flag yet. The refresh interval is configurable via `refresh_interval_secs` in `${XDG_CONFIG_HOME:-~/.config}/psmem/config.toml` or `--refresh-interval` (first user-config setting; malformed files and unknown keys are errors).
- Rust user config (`${XDG_CONFIG_HOME:-~/.config}/psmem/config.toml`) gained default `top_n` and `filter` settings plus a `sort` presentation order (`memory` default, `name`, or `procs`), overridable per run with `-n`, `-p`, and `--sort`. The config file is now read in every mode (previously TUI only); the other implementations still ignore it. Selection stays by memory — `sort` only reorders the shown rows.
- Rust TUI: `/` opens an interactive search that filters by program name as you type (case-insensitive substring, on top of the `-p`/config filter, persisting across refreshes). Enter keeps the filter, Esc clears it, Backspace edits it; `q` typed in search mode searches instead of quitting, and Ctrl-C always quits. The prompt sits in the bottom status line while searching and shows the match count; matched text in program names is highlighted.
- Rust TUI: `t` toggles a per-process tree as rows in the live table (parent/child by ppid, depth-first ordered by PSS, branch prefixes and `name (pid N)` in the PROGRAM column with the usual SHARE/USE% columns). `j`/`k`/arrow keys/PgUp/PgDn move the highlighted selected row with the scroll window following it; the `-p`/config filter and search narrow it, keeping matches plus their ancestors. Tree data loads on entering the view and refreshes with it.
- `just run [impl] [args...]` forwards extra arguments to the implementation (for example `just run rust --tui`), and every implementation's `run` recipe now builds its local dev binary and executes it directly: Rust and Zig dropped their release/`zig build run` forms (debug/profile-default builds, which also removes the Zig `b.args` forwarding limitation), Go builds to `build/psmem_go` instead of `go run`, Assembly gained a `run` recipe, and Blood dropped `--release`.

## [0.7.0] - 2026-12-30

The launcher advances to `0.7.0`; implementation versions are independent
(Go and Rust stay at `0.1.3`, the rest at `0.1.0`).

### Added

- Four implementations, each a port of the C scan with the same flags, table, JSON schema, and parallel design: Assembly (`psmem_asm`, x86-64 only), C++ (`psmem_cpp`), Fortran (`psmem_fortran`), and Ada (`psmem_ada`). The installer, launcher menu, and `just run` accept them.

## [0.6.8] - 2026-12-28

The launcher advances to `0.6.8`; implementation versions remain
independent (Go and Rust stay at `0.1.3`, the rest at `0.1.0`).

### Changed

- Bench chart alternates name/value colour white and gray per implementation.
- The multi-version changelog is now injected into the git history itself:
  every release boundary carries the changelog state and launcher version
  of its era (see the `v0.1.0`–`v0.6.8` and `rust-v0.1.0`–`rust-v0.1.3`
  tags).

## [0.6.7] - 2026-12-26

### Changed

- Blood installer/justfile builds now pass `--release --opt 3` (measured no difference on toolchain 0.0.23 — 103.7 ms default vs 102.2 ms release, identical binary; the serial scan is kernel `/proc`-bound). Zig ReleaseSafe vs ReleaseFast also measured identical (19.5 ms vs 19.7 ms), so Zig keeps ReleaseSafe.

## [0.6.6] - 2026-12-26

### Changed

- C, Odin, and D scans are now parallel (dynamic pid counter across one worker per CPU, per-worker aggregation merged after join, like Go/Rust/Zig/Nim): ~100 ms → ~20 ms wall time on this host, in line with the other parallel impls. C links pthreads, Odin workers read via the heap allocator (per-thread temp arenas had ballooned peak memory to ~63 MiB), D uses `core.thread` workers with `std.parallelism.totalCPUs` for the count. Mojo remains serial (1.3 has no public thread API, only private pthread FFI).

## [0.6.5] - 2026-12-26

### Changed

- Bench diagram polish: thin bars (U+25AC rectangles, no empty lines between rows, one blank line after the legend), values left of the bars right-aligned in a column, and mean only (stddev dropped).

## [0.6.4] - 2026-12-26

### Changed

- Bench output is one grouped horizontal diagram: per implementation an orange CPU bar (mean wall time) directly above a light-green memory bar (mean peak memory), each scaled to its own metric's worst value, capped to terminal width. Replaces the side-by-side/vertical charts.

## [0.6.3] - 2026-12-26

### Changed

- Bench hides raw hyperfine output (shown only on failure) and shows a spinner/progress bar with the current benchmark and elapsed time on a terminal while benchmarks run.

## [0.6.2] - 2026-12-26

### Changed

- Bench chart rendering moves to `scripts/bench_chart.py` (python3 stdlib; skipped with a warning when `python3` is missing), with chart rows separated and bars coloured per implementation.

## [0.6.1] - 2026-12-26

### Added

- Charts of the hyperfine results in `bench` output, including a peak-memory chart alongside wall time.

## [0.6.0] - 2026-12-26

### Added

- Root `justfile` `bench` recipe: benchmarks every installed implementation (`psmem_*` found on `PATH`) with `hyperfine -N --warmup 5 'psmem_<impl> -n 100'` and exports hyperfine JSON. Errors when hyperfine or no installed binaries are found.

## [0.5.0] - 2026-12-26

Four more implementations bring the total to nine.

### Added

- C implementation `psmem_c` 0.1.0 in `implementations/c`, Odin implementation `psmem_odin` 0.1.0 in `implementations/odin`, D implementation `psmem_d` 0.1.0 in `implementations/d`, and Mojo implementation `psmem_mojo` 0.1.0 in `implementations/mojo`, each with its own `AGENTS.md`, `justfile`, and `.gitignore`. Mojo's scan is serial (like Blood), as are C, Odin, and D at introduction (parallel in `0.6.6`). `install.sh all` now installs nine implementations; the root `just run` menu lists all nine.

## [0.4.2] - 2026-12-26

### Changed

- Zig and Nim scans are now parallel (one thread per CPU, pids pulled from a shared counter, per-thread totals merged); Go and Rust replaced static contiguous chunks with the same dynamic counter. `smaps_rollup` reads dominate wall time and their cost varies hugely per process, so serial/static scans took ~4x longer on process-heavy hosts (895 ms vs ~230 ms in one hyperfine run). Blood remains serial: its stdlib has no threads. Nim builds now pass `--threads:on` (installer and justfile).

## [0.4.1] - 2026-12-26

### Added

- Arrow-key installer prompts on a terminal: single-select for action/default, checkbox multi-select for implementations (`space` toggle, `a`/first `[all]` row for all, Enter confirm, `q` quits), with numbered prompts as fallback. Terminal settings are restored on exit, `q`, or Ctrl-C.

## [0.4.0] - 2026-12-26

### Changed

- `install.sh` presentation: header, menus annotated with build-tool availability and installed state, coloured status on a terminal (`NO_COLOR` honoured, plain when piped), and per-implementation build output shown only on failure. Still POSIX `sh` — no Go/Rust installer, so installing one implementation never requires another's toolchain.

## [0.3.2] - 2026-12-26

### Changed

- `install.sh` preflights build tools per implementation before building anything, and the toolchains are documented in the implementation `AGENTS.md` files.

## [0.3.1] - 2026-12-26

### Added

- Nim implementation `psmem_nim` 0.1.0 in `implementations/nim`, with its own
  `AGENTS.md`, `justfile`, and `.gitignore`.
- `install.sh` and the root `just run` menu accept `zig`, `nim`, and `blood`; `install.sh all` installs five implementations.
- Root `justfile` `just run` takes an implementation name (`go`, `rust`, `zig`, `nim`, `blood`) instead of only prompting.

## [0.3.0] - 2026-12-26

### Added

- Zig implementation `psmem_zig` 0.1.0 in `implementations/zig`, with its own
  `AGENTS.md`, `justfile`, and `.gitignore`.
- Blood implementation `psmem_blood` 0.1.0 in `implementations/blood`
  (pre-alpha toolchain), with its own `AGENTS.md`, `justfile`, and `.gitignore`.
- Root `justfile` with `just run [impl]`, which runs the named implementation
  or prompts when no name is given. Each implementation has a `justfile` with a `run` recipe.

## [0.2.0] - 2026-12-26

### Changed

- Repository restructured as one project with several implementations under
  `implementations/`. The Go implementation moved to `implementations/go`, and
  its module path is now `github.com/hikemu/psmem/implementations/go`.
- The Rust implementation (formerly `rsmem`, history merged) lives in
  `implementations/rust`.
- Binaries are named `psmem_go` and `psmem_rust`. `psmem_go --version` now prints its version.
- Building with `go build -o psmem .` or `go install .` from the repository root
  is replaced by `install.sh`.

### Added

- `psmem` launcher: runs the default implementation. `psmem impl` lists the
  implementations, `psmem impl NAME` sets the default, and `psmem --version` and
  `psmem --help` report both the launcher and the implementation.
- `install.sh`: install or uninstall `go`, `rust`, or `all`, into `~/.local/bin`
  (override with `PREFIX`). It stores the default in `~/.config/psmem/impl`
  (respects `XDG_CONFIG_HOME`).

## [0.1.3] - 2026-12-20

### Changed

- Default `-n` is 50 instead of 20.
- Table rows are listed smallest first, so the largest program is at the bottom.
  Selection of the top N is unchanged.

## [0.1.2] - 2026-12-20

### Changed

- The `/proc` scan runs on one goroutine per CPU, then merges the per-name
  totals. Output is unchanged.
- `smaps_rollup` is read before `comm`, so a skipped process costs one failed read.

## [0.1.1] - 2026-12-20

### Fixed

- Processes that vanish during the scan, and kernel threads whose
  `smaps_rollup` returns ESRCH, are no longer counted as skipped.
- The "skipped ... run as root" note is hidden when running as root.

### Chore

- Ignore the built `psmem` binary.

## [0.1.0] - 2026-12-20

### Added

- Per-program PSS report for Linux: process count, memory in human units,
  share bar, and percentage, read from `/proc`.
- `-n` (top N, default 20; 0 shows all), `-p` (case-insensitive name filter),
  and `--json`.
- Color by share (green below 10%, yellow 10-25%, red above 25%), with NO_COLOR
  and non-TTY fallback.
- README with build steps, an AI-assisted disclaimer, and a screenshot.
