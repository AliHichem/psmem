# AGENTS.md: Fortran (`psmem_fortran`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0: `VERSION` in `src/psmem.f90`. `--version` prints `psmem_fortran 0.1.0`.
- Built with `gfortran` directly; Fortran 2008 (`-std=f2008`), developed on GFortran 16.2.
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_fortran: <msg>` plus `run 'psmem_fortran --help' for usage` on stderr.
- Modules (`src/`, in dependency order):
  - `psmem_libc.f90`: `bind(C)` interfaces to libc/pthreads, `write_fd` (retries short writes, returns errno), `c_string`.
  - `psmem_parse.f90`: pure `/proc` parsers, pid check, comm strip, lossy UTF-8.
  - `psmem_format.f90`: `format_kb`, serde-style `share_text`, code-point count/truncate.
  - `psmem_report.f90`: program aggregation, merge, byte-order sort, case-insensitive filter.
  - `psmem_scan.f90`: `/proc` scan, one pthread per CPU pulling pids from a shared index.
  - `psmem_render.f90`: growable output buffer, table and JSON rendering.
  - `psmem_args.f90`: argv parsing with `strtol`-compatible `-n` validation.
  - `psmem.f90`: program entry, output, exit codes.
- Dependencies: libc, libm (via gfortran runtime), and pthreads (`-pthread`). `SIGPIPE` ignored: a closed pipe is not an error, other write errors exit 1.
- Procfs reads use `open`/`read` to EOF. Caps: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable.
- Unit tests: Fortran program `tests/test_parse.f90`, linked against `psmem_libc`, `psmem_parse` and `psmem_format`; exits 1 on any failure.

## Deviations from C

- Shared scan index uses a `pthread_mutex` instead of C11 atomics: `atomic_fetch_add`/`atomic_cas` are Fortran 2018 and unavailable under `-std=f2008`.
- Counts and sizes are `int64`; C uses `uint64`. Values ≥ 2^63 differ; unreachable for `/proc` sizes.
- `-n` overflow is detected by digit count and lexicographic comparison against `LONG_MAX` / `LONG_MIN` magnitude; the C `strtol` errno check is replicated, not called.
- `-p` is ASCII case-insensitive; C matches the same way.
- Floats are formatted only for `share_text` and the table `USE%` column, via `F0.p` / `ES` with a read-back round-trip check.

## Checks

From `implementations/fortran`:

```sh
just test
gfortran -O2 -std=f2008 -Wall -Wextra -pthread -J build -o build/psmem_fortran src/psmem_libc.f90 src/psmem_parse.f90 src/psmem_format.f90 src/psmem_report.f90 src/psmem_scan.f90 src/psmem_render.f90 src/psmem_args.f90 src/psmem.f90
```
