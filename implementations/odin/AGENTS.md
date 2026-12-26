# AGENTS.md: Odin (`psmem_odin`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0: `VERSION` in `main.odin`. `--version` prints `psmem_odin 0.1.0`.
- Built with `odin build .` directly; developed on Odin `dev-2026-12a` (rolling nightly tags).
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (Unicode case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_odin: <msg>` on stderr.
- Files (one `main` package):
  - `main.odin`: args, scan (parallel: one `core:thread` worker per CPU pulling pids from a mutex-guarded dynamic counter, per-thread aggregation merged after join; workers read via the heap allocator because per-thread temp arenas ballooned peak memory to ~63 MiB), aggregation, table and JSON rendering, terminal queries.
  - `parse.odin`: pure `/proc` parsers, pid check, comm strip, lossy UTF-8.
  - `format.odin`: `format_kb`, serde-style `share_text`, code-point count/truncate.
  - `parse_test.odin`: `@(test)` unit tests (`odin test .`).
- Dependencies: Odin core only (`core:sys/posix` for the scan edge, plus local `foreign` declarations for `ioctl`/`getenv`/`opendir`/`readdir`).
- Procfs reads use `posix.open`/`read` to EOF (`/proc` reports size 0), capped: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable.

## Deviations from Rust

- `SIGPIPE` is not ignored: piping to `head` can kill the process with SIGPIPE (exit 141) instead of exiting quietly.
- Pretty mode colours bar and percent only (like Nim), no table borders.
- `odin test .` reports tracking-allocator leaks for the test-only allocations; tests pass.

## Checks

From `implementations/odin`:

```sh
just test
odin build . -out:build/psmem_odin -o:speed
```
