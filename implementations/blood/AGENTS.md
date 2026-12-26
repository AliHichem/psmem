# AGENTS.md: Blood implementation (`psmem_blood`)

Read the root `AGENTS.md` first. It covers the launcher, installer, versions, and working rules.

## Facts

- Package: `psmem_blood` 0.1.0 (`package.blood`), Blood toolchain v0.0.23. Single namespace `psmem_blood`.
- Binary: `psmem_blood`. Built with `blood build -o psmem_blood` from `implementations/blood`.
- Version: `psmem_blood --version` prints `psmem_blood 0.1.0`.
- Flags: `-n N` (default 50, 0 = all), `-p NAME` (case-insensitive substring), `--json`, `-V`/`--version`, `-h`/`--help`.
- Modules:
  - `main.blood`: argument parsing, output selection, wiring, exit codes.
  - `parse.blood`: pure parsers for `/proc` text formats and KiB formatting (tested).
  - `collect.blood`: `/proc` scan, per-program aggregation, filter, share (tested).
  - `json.blood`: JSON output with the shared schema (tested).
  - `render.blood`: table layout, bars, colors, units (tested).
  - `term.blood`: terminal width via `std.sys.Tty`; `NO_COLOR` check.
- Tests are in `*_tests.blood` and read no live `/proc` data.
- Read-only: reads `/proc` and the terminal size only. It spawns no processes. No FFI.
- Exit codes: 0 on success, 1 on error (bad flag, unreadable `/proc` or `/proc/meminfo`).

## Checks

Run from `implementations/blood`:

```sh
blood check
blood test
blood lint
blood build -o psmem_blood
```

## Maintenance

Keep this file in sync with any change to the package name, binary name, flags, module list, or toolchain version. See the root `AGENTS.md` "Maintaining this file" section.
