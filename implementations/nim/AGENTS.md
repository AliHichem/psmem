# AGENTS.md: Nim implementation (`psmem_nim`)

Read the root `AGENTS.md` first. It covers the launcher, installer, versions, and working rules.

## Facts

- Package: `psmem_nim` 0.1.0. No nimble file; built directly with `nim c`. Minimum Nim 2.0; developed on 2.4.4.
- Binary: `psmem_nim`, built with `nim c -d:release --out:... src/main.nim` (the installer writes `$bindir/psmem_nim`; `just run` writes `build/psmem_nim`).
- Version: the `version` constant in `src/main.nim`. `psmem_nim --version` prints `psmem_nim 0.1.0`.
- Flags: `-n N` / `-nN` (default 50, 0 or negative = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag exits 1 with `psmem_nim: <msg>` on stderr.
- Modules:
  - `main.nim`: argument parsing, output selection, wiring.
  - `parse.nim`: pure parsers for `/proc` text formats (tested).
  - `collect.nim`: `/proc` scan and per-program aggregation, serial (tested).
  - `json.nim`: JSON output with the shared schema, serde-style share numbers (tested).
  - `render.nim`: table, bars, units, plain and pretty modes (tested).
  - `term.nim`: stdout TTY check, width via `TIOCGWINSZ`, root check (`importc` to libc).
- Dependencies: none. Only the Nim standard library and libc.
- Read-only: reads `/proc` and the terminal size only. It spawns no processes.
- Procfs reads are done with `posix.open`/`read` to EOF, because `/proc` files report size 0. Per-file caps: 64 KiB for a pid file, 1 MiB for meminfo; exceeding a cap counts as unreadable.
- Known deviations from the Rust implementation:
  - The skipped-process note goes to stderr and only when not root (per the shared contract); Rust writes it to stdout.
  - The scan is serial; Rust uses a thread pool. Output does not depend on it.
  - A process that vanishes between listing and reading (ENOENT) counts as "no address space", not "skipped".
  - `-p` matches ASCII case-insensitively; Rust uses Unicode lowercasing.
  - Pretty mode (TTY) adds ANSI colour to the bar and percentage with the plain layout; it does not draw comfy-table borders.
  - JSON `share_percent` is the shortest fixed-decimal (up to 20 digits) that round-trips, or scientific for values below 1e-6. Matches serde_json for ordinary shares.
  - A closed stdout pipe is not special-cased: the write error goes to the catch-all and exits 1.
  - `just run` in this directory forwards arguments; the root `just run` passes only the implementation name.
- Unit tests use `std/unittest` with `import ../src/<module>`.

## Checks

Run from `implementations/nim`:

```sh
just test
nim c -d:release --nimcache:build/nimcache --out:build/psmem_nim src/main.nim
```

## Maintenance

Keep this file in sync with any change to the binary name, flags, module list, or the Nim version requirement. See the root `AGENTS.md` "Maintaining this file" section.
