# Changelog

All notable changes to rsmem are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2027-01-02

### Added

- Interactive terminal UI (`-t`/`--tui`, also `-tui`): the same table on an
  alternate screen, rescanning every 2 seconds by default, `q`/Esc/Ctrl-C
  to quit. Conflicts with `--json`; requires a TTY.
- User config at `${XDG_CONFIG_HOME:-~/.config}/psmem/config.toml`:
  `refresh_interval_secs`, `top_n`, and `filter` defaults plus a `sort`
  presentation order (`memory` default, `name`, or `procs`), each
  overridable per run (`--refresh-interval`, `-n`, `-p`, `--sort`).
  Malformed files and unknown keys are errors.
- TUI search (`/`): live case-insensitive filtering by program name in the
  bottom status line, on top of the `-p`/config filter; Enter keeps it,
  Esc clears it. Matched text is highlighted.
- TUI process tree (`t`): per-process rows in the live table (branch
  prefixes, `name (pid N)`, SHARE/USE% columns), searchable with matches
  plus ancestors kept. `j`/`k`/arrows/PgUp/PgDn move the highlighted
  selected row and the scroll window follows it.

## [0.1.3] - 2026-12-20

### Changed

- Default `-n` is 50 instead of 20.
- Table rows are listed smallest first, so the largest program is at the bottom.
  Selection of the top N is unchanged.

## [0.1.2] - 2026-12-20

### Changed

- The `/proc` scan runs on one thread per available core, then merges the
  per-name totals. Output is unchanged.
- `smaps_rollup` is read before `comm`, so a skipped process costs one failed read.

## [0.1.1] - 2026-12-20

### Fixed

- Processes that vanish during the scan, and kernel threads whose `smaps_rollup`
  returns ESRCH, are no longer counted as skipped. The match uses the raw errno,
  because Rust reports ESRCH as `Uncategorized`, not `NotFound`.
- The "skipped ... run as root" note is hidden when running as root.

### Changed

- Table output matches the Go version's frame and ellipsis truncation.

## [0.1.0] - 2026-12-20

### Added

- Per-program PSS report for Linux: process count, memory in human units,
  share bar, and percentage, read from `/proc`.
- `-n` (top N, default 20; 0 shows all), `-p` (case-insensitive name filter),
  and `--json` (same schema as psmem).
- Color by share (green below 10%, yellow 10-25%, red above 25%), with NO_COLOR
  and non-TTY fallback.
- README with an AI-assisted disclaimer and a screenshot.
