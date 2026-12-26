# AGENTS.md: Nim (`psmem_nim`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0: `version` constant in `src/main.nim`. `--version` prints `psmem_nim 0.1.0`.
- Built with `nim c` directly; no nimble file. Minimum Nim 2.0.
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_nim: <msg>` on stderr.
- Modules (`src/`):
  - `main.nim`: args, output selection, wiring.
  - `parse.nim`: pure `/proc` parsers (tested).
  - `collect.nim`: scan and per-program aggregation, serial (tested).
  - `json.nim`: shared JSON schema (tested).
  - `render.nim`: table, bars, units, plain and pretty modes (tested).
  - `term.nim`: TTY check, width via `TIOCGWINSZ`, root check (`importc` to libc).
- Dependencies: none beyond the standard library and libc.
- Procfs reads use `posix.open`/`read` to EOF (`/proc` reports size 0). Caps: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable.
- Unit tests: `std/unittest`, `import ../src/<module>`. Tests: `tests/test_*.nim`.

## Deviations from Rust

- Skipped-process note: stderr, only when not root. Rust writes stdout.
- Serial scan; Rust uses a thread pool. Output does not depend on it.
- ENOENT (vanished between listing and reading) = no address space, not skipped.
- `-p` is ASCII case-insensitive; Rust uses Unicode lowercasing.
- Pretty mode adds ANSI colour to bar and percent; no comfy-table borders.
- JSON `share_percent`: shortest fixed decimal (≤20 digits) that round-trips; scientific below 1e-6. Matches serde_json for ordinary shares.
- Closed stdout pipe is not special-cased: write error → exit 1 (untested).
- `just run` here forwards args; root `just run nim` passes only the name.

## Checks

From `implementations/nim`:

```sh
just test
nim c -d:release --nimcache:build/nimcache --out:build/psmem_nim src/main.nim
```
