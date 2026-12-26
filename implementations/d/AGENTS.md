# AGENTS.md: D (`psmem_d`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0: `version_` in `main.d`. `--version` prints `psmem_d 0.1.0`.
- Built with `ldc2` directly; no dub project (the `dub` shebang line is inert). Developed on LDC 1.43.0 (DMD frontend 2.113.0, LLVM 22).
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (Unicode case-insensitive substring via `std.uni.toLower`, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_d: <msg>` on stderr.
- One file, `main.d`: pure parsers, formatting, scan (parallel: one `core.thread` worker per CPU pulling pids from a shared atomic counter, per-worker aggregation merged after join; worker count from `std.parallelism.totalCPUs`), aggregation, table and JSON rendering, terminal queries (`ioctl`/`geteuid` via `extern(C)` declarations), `unittest` blocks at the end.
- Dependencies: Phobos only. `SIGPIPE` ignored; a closed pipe is not an error.
- Procfs reads use `std.file.read` to EOF (`/proc` reports size 0), capped: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable. ENOENT = no address space, not skipped.
- `main` is inside `version (Unittest) {} else { ... }` so `-unittest` builds get the generated test runner.

## Deviations from Rust

- Pretty mode colours bar and percent only (like Nim), no table borders.

## Checks

From `implementations/d`:

```sh
just test
ldc2 -O -of=build/psmem_d main.d
```
