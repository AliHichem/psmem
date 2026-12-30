# AGENTS.md: C++ (`psmem_cpp`)
Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts
- Version 0.1.0: `kVersion` in `src/main.cpp`. `--version` prints `psmem_cpp 0.1.0`.
- Built with `c++` directly; no build system. C++17; POSIX calls via `<dirent.h>`, `<fcntl.h>`, `<unistd.h>`, `<sys/ioctl.h>`.
- Flags: `-n N` / `-nN` (default 50, <=0 = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty clears), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1, `psmem_cpp: <msg>` on stderr.
- Modules (`src/`): `main.cpp` (scan, parallel workers, filter, JSON, table, args, main), `parse.hpp`/`parse.cpp` (procfs text parsers, pid check, comm strip, lossy UTF-8), `format.hpp`/`format.cpp` (format_kb, share_text, code-point count/truncate).
- Scan: workers pull pid indices from one `std::atomic<std::size_t>` (fetch_add, relaxed). Each worker owns an `unordered_map` aggregation; the main thread merges them after join in worker order, then sorts (PSS descending, then name bytewise).
- Dependencies: libc, libm, pthreads (`-pthread`). `SIGPIPE` ignored: a closed pipe is not an error, other write errors exit 1.
- Procfs reads use `open`/`read` to EOF (`/proc` reports size 0). Caps: 64 KiB per pid file, 1 MiB for meminfo; over cap = unreadable.
- Unit tests: plain assert-style `tests/test_parse.cpp`, linked against `parse.cpp` and `format.cpp`.

## Deviations from C
- Modules are C++ (`std::string`, `std::vector`, `std::unordered_map`, `std::thread`) instead of the hand-rolled `Str` buffer, `Report` array, and `malloc`/`free` ownership. Lifetimes are RAII.
- Parse and read errors are enums and `std::optional` values, not malloc'd NULL returns.
- Worker failure to start a thread is `std::system_error`, caught; the calling thread runs the loop if no thread starts, as in C.
- Aggregation uses `unordered_map` keyed by name, not a linear merge. Output order is unchanged: the final sort is explicit.
- `-p` is ASCII case-insensitive; Rust uses Unicode lowercasing (same as C).
- Table is plain (no styling), like the C implementation; pretty mode colours bar and percent only.

## Checks
From `implementations/cpp`:
```sh
just test
c++ -O2 -std=c++17 -Wall -Wextra -pthread -o build/psmem_cpp src/main.cpp src/parse.cpp src/format.cpp
```
