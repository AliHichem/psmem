# AGENTS.md: Zig (`psmem_zig`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Package `psmem_zig` 0.1.0 (`build.zig.zon`), minimum Zig 0.17.1.
- Version: `version` constant in `src/main.zig`. `--version` prints `psmem_zig 0.1.0`.
- Flags: `-n N` / `-nN` (default 50, ≤0 = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty ignored), `--json`, `--version`, `-h` / `--help`. Bad flag: exit 1.
- Modules (`src/`):
  - `main.zig`: args, output selection, wiring.
  - `parse.zig`: pure `/proc` parsers (tested).
  - `collect.zig`: scan and per-program aggregation; one thread per CPU pulls pids from a shared counter (per-thread arenas, merged) (tested).
  - `json.zig`: shared JSON schema (tested).
  - `render.zig`: table, bars, units, plain and pretty modes (tested).
  - `term.zig`: TTY check, width via `TIOCGWINSZ`.
- Dependencies: Zig standard library only.
- Procfs reads use `readerStreaming`: `/proc` reports size 0, so a size-aware reader returns nothing.
- Ignored by `.gitignore`: `zig-out/`, `.zig-cache/`.

## Deviations from Rust

- Skipped-process note: stderr, per the shared contract. Rust writes stdout.
- Vanished process (between listing and reading) = no address space, not skipped.
- `-p` is ASCII case-insensitive; Rust uses Unicode lowercasing.
- Pretty mode approximates comfy-table and owo-colors. Plain mode is the byte-exact target.
- `zig build run` does not forward args (Zig 0.17 removed `b.args`), so the `run` recipe builds and executes `zig-out/bin/psmem_zig` directly with `{{args}}`.

## Checks

From `implementations/zig`:

```sh
zig build test
zig build -Doptimize=ReleaseSafe
# ReleaseSafe vs ReleaseFast measured identical (19.5 ms vs 19.7 ms hyperfine mean, 2026-12-26); keep ReleaseSafe for its safety checks.
```
