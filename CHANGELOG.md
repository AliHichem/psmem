# Changelog

All notable changes to rsmem are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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
