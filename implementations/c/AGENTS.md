# AGENTS.md: C (`psmem_c`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0: `VERSION` in `src/main.c`. `--version` prints `psmem_c 0.1.0`.
- Built with `cc` directly; no build system. C11; developed on GCC 16.2.
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_c: <msg>` on stderr.
- Modules (`src/`):
  - `main.c`: args, scan (parallel: one pthread per CPU pulling pids from an atomic dynamic counter, per-thread aggregation merged after join), table and JSON rendering, terminal queries.
  - `parse.c`/`parse.h`: pure `/proc` parsers, pid check, comm strip, lossy UTF-8 (tested).
  - `format.c`/`format.h`: `format_kb`, serde-style `share_text`, code-point count/truncate (tested).
- Dependencies: libc, libm, and pthreads (`-pthread` in installer/justfile). `SIGPIPE` ignored: a closed pipe is not an error, other write errors exit 1.
- Procfs reads use `open`/`read` to EOF (`/proc` reports size 0). Caps: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable.
- Unit tests: plain C asserts in `tests/test_parse.c`, linked against `parse.c` and `format.c`.

## Deviations from Rust

- `-p` is ASCII case-insensitive; Rust uses Unicode lowercasing.
- Table is plain (no lipgloss/comfy-table styling), like Nim's plain mode; pretty mode colours bar and percent only.

## Checks

From `implementations/c`:

```sh
just test
cc -O2 -std=c11 -Wall -Wextra -o build/psmem_c src/main.c src/parse.c src/format.c -lm
```
