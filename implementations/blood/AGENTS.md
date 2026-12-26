# AGENTS.md: Blood (`psmem_blood`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Package `psmem_blood` 0.1.0 (`package.blood`), toolchain v0.0.23 (pre-alpha). Single namespace.
- Flags: `-n N` (default 50, 0 = all), `-p NAME` (case-insensitive substring), `--json`, `-V` / `--version`, `-h` / `--help`.
- Exit codes: 0 success; 1 on error (bad flag, unreadable `/proc` or `/proc/meminfo`).
- Modules:
  - `main.blood`: args, output selection, wiring, exit codes.
  - `parse.blood`: `/proc` parsers and KiB formatting (tested).
  - `collect.blood`: scan, aggregation, filter, share (tested).
  - `json.blood`: shared JSON schema (tested).
  - `render.blood`: table, bars, colours, units (tested).
  - `term.blood`: width via `std.sys.Tty`; `NO_COLOR` check.
- Tests: `*_tests.blood`; they read no live `/proc` data.
- No FFI.

## Deviations from Rust

- Serial scan: Blood stdlib (toolchain 0.0.23) has no threads, and no impl may spawn processes. Parallel impls are ~4x faster on process-heavy hosts; output does not depend on it. Measured 2026-12-26: `--release --opt 3` vs default build is identical here (103.7 ms vs 102.2 ms hyperfine mean, same binary size) — the serial scan is bound by kernel `/proc` walks, not codegen. The installer still passes the release flags.

## Checks

From `implementations/blood`:

```sh
blood check
blood test
blood lint
blood build --release --opt 3 -o psmem_blood
```
