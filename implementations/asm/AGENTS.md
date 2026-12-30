# psmem asm implementation

## Facts
- Version 0.1.0; `psmem_asm --version` prints `psmem_asm 0.1.0`.
- x86_64 only. GNU as (AT&T syntax), System V ABI. No C in the implementation; `tests/test_asm.c` is the only C file.
- Stdout matches the C reference (`implementations/c/`) byte-for-byte for the same `/proc` state.

## Modules
- `src/parse.s`: `/proc` field parsing (`kb_field`, `smaps_rollup_pss`, `mem_total`), pid name check, comm stripping.
- `src/utf8.s`: lossy UTF-8 conversion (invalid byte becomes U+FFFD).
- `src/format.s`: KiB/MiB/GiB text and share percent text.
- `src/cp.s`: code-point counting and truncation with an ellipsis.
- `src/procfs.s`: capped file reads and per-process PSS reads.
- `src/workers.s`: report insertion, worker loop, program ordering, `-p` filter.
- `src/scan.s`: `/proc` enumeration, parallel scan with `lock xadd` work queue, merge.
- `src/str.s`: growable output buffer.
- `src/report.s`: top-N count and share computation.
- `src/json.s`: JSON rendering.
- `src/table.s`: aligned table rendering with optional color.
- `src/main.s`: argument parsing, program flow, output and error handling.

## Deviations from C
- `-p` matching is ASCII case-insensitive (C uses `tolower`).
- Share percentages convert pss and used with signed `cvtsi2sdq`; results are exact for values below 2^63 KiB.

## Checks
- `just build` builds `build/psmem_asm`.
- `just test` builds and runs `build/test_asm`.
