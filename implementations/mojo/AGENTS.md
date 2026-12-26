# AGENTS.md: Mojo (`psmem_mojo`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0: `VERSION` in `main.mojo`. `--version` prints `psmem_mojo 0.1.0`.
- Built with `mojo build` directly; no project file. Mojo 1.3.0 (installed as the `mojo` Python package, e.g. `uv pip install mojo` in a venv whose `bin` is on `PATH`). Stdlib modules are under `std.*` (1.x layout).
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (Unicode case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_mojo: <msg>` on stderr.
- Files:
  - `main.mojo`: everything — pure parsers, formatting, scan (serial), aggregation, insertion sort, table and JSON rendering, terminal queries (`ioctl` into a stack allocation and `geteuid` via `external_call`).
  - `test_main.mojo`: standalone test program importing `main` (same directory); run it with `mojo run test_main.mojo`. There is no `mojo test` command.
- Dependencies: Mojo stdlib and libc (FFI) only.
- Procfs reads use `Path.read_bytes` to EOF (`/proc` reports size 0), capped: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable. `IOErrorKind.not_found` = no address space, not skipped. Bytes are decoded with a lossy UTF-8 decoder written here (comm names may be invalid UTF-8).

## Deviations from Rust

- Scan is serial (like Blood): Mojo 1.3.0 has no public thread API (only private pthread FFI under `std.sys.libc._pthread`), so ~5x wall time of the parallel impls.
- Output goes through `print`, which does not raise: a closed pipe is not special-cased (the process may die on SIGPIPE instead of exiting quietly).
- Pretty mode colours bar and percent only (like Nim), no table borders.

## Checks

From `implementations/mojo`:

```sh
just test
mojo build main.mojo -o build/psmem_mojo
```
