# AGENTS.md: Ada (`psmem_ada`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Version 0.1.0, same as C. `--version` prints `psmem_ada 0.1.0`; the program name is `psmem_ada` in usage and error messages.
- Built with GNAT 16.2.1 `gnatmake`; Ada 2022 (`-gnat2022`), `-gnatwa -gnatyg` clean.
- Flags, exit codes and messages match `implementations/c/src/main.c`.
- Dependencies: GNAT runtime and libc only. No pthread: parallelism uses Ada tasks.
- Procfs reads use POSIX `open`/`read` to EOF through `pragma Import`. Caps: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable.
- `SIGPIPE` ignored (`signal (13, SIG_IGN)`); EPIPE on stdout is silent; other write errors exit 1.

## Modules

- `main.adb`: argv handling, signal setup, scan, filter, render, single output write, terminal queries (`isatty`, `ioctl`, `geteuid`, `getenv`).
- `src/psmem-parse.ads/.adb`: pure `/proc` parsers, pid check, comm strip, lossy UTF-8.
- `src/psmem-format.ads/.adb`: `Format_Kb`, serde-style `Share_Text`, `Percent_Text`, code-point count and truncate.
- `src/psmem-scan.ads/.adb`: `/proc` scan. Protected `Pid_Source` hands out pid indices; one `Worker` task per online CPU (capped at pid count) aggregates into its own `Report`; reports merge after `Wait_All`. If no task can be created, the worker loop runs on the main task.
- `src/psmem-render.ads/.adb`: JSON and table output.
- `src/psmem-args.ads/.adb`: argument parsing, usage text.
- `tests/test_parse.adb`: unit tests for `Psmem.Parse` and `Psmem.Format`.

## Deviations from C

- `U64` is a local `mod 2**64` type in `Psmem.Parse`, not `Interfaces.Unsigned_64`, which did not resolve `*` under this toolchain. Values and wrap-around are identical.
- `struct dirent` is hard-coded for glibc x86-64: `d_name` at offset 19. `struct winsize` is hard-coded as four `unsigned short`; `TIOCGWINSZ` is `16#5413#`. Other platforms are not supported.
- `ioctl` is imported with a fixed three-argument profile (it is variadic in C).
- Threads: Ada tasks and a protected `Pid_Source` replace pthreads and the atomic counter. Output does not depend on merge order because program names are unique after merge and the sort is total.
- EPIPE detection reads `errno` after the `Ada.Text_IO` write fails, since Text_IO does not expose it.
- `-p` is ASCII case-insensitive, as in C.
- `Share_Text` keeps `snprintf`'s sign and does not rewrite the exponent sign as C does; ordinary values print identically.

## Checks

From `implementations/ada`:

```sh
just test
gnatmake -O2 -gnat2022 -gnatwa -gnatyg -aIsrc -D build -o build/psmem_ada main.adb
```
