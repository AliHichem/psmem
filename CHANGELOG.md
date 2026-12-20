# Changelog

All notable changes to rsmem are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-20

### Added

- Per-program PSS report for Linux: process count, memory in human units,
  share bar, and percentage, read from `/proc`.
- `-n` (top N, default 20; 0 shows all), `-p` (case-insensitive name filter),
  and `--json` (same schema as psmem).
- Color by share (green below 10%, yellow 10-25%, red above 25%), with NO_COLOR
  and non-TTY fallback.
- README with an AI-assisted disclaimer and a screenshot.
