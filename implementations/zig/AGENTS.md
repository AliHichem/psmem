# AGENTS.md: Zig implementation (`psmem_zig`)

Read the root `AGENTS.md` first. It covers the launcher, installer, versions, and working rules.

## Facts

- Package: `psmem_zig` 0.1.0 (`build.zig.zon`), minimum Zig 0.17.1.
- Binary: `psmem_zig`, built with `zig build -Doptimize=ReleaseSafe` and installed from `zig-out/bin/psmem_zig`.
- Version: the `version` constant in `src/main.zig`. `psmem_zig --version` prints `psmem_zig 0.1.0`.
- Flags: `-n N` / `-nN` (default 50, 0 or negative = all), `-p NAME` / `-pNAME` (ASCII case-insensitive substring, empty ignored), `--json`, `--version`, `-h` / `--help`. Bad flag exits 1.
- Modules:
  - `main.zig`: argument parsing, output selection, wiring.
  - `parse.zig`: pure parsers for `/proc` text formats (tested).
  - `collect.zig`: `/proc` scan and per-program aggregation, serial (tested).
  - `json.zig`: JSON output with the shared schema (tested).
  - `render.zig`: table, bars, units, plain and pretty modes (tested).
  - `term.zig`: stdout TTY check and width via `TIOCGWINSZ`.
- Dependencies: none. Only the Zig standard library.
- Read-only: reads `/proc` and the terminal size only. It spawns no processes.
- Known deviations from the Rust implementation:
  - The skipped-process note goes to stderr (per the shared contract); Rust writes it to stdout.
  - The scan is serial; Rust uses a thread pool. Output does not depend on it.
  - A process that vanishes between listing and reading counts as "no address space", not "skipped".
  - `-p` matches ASCII case-insensitively; Rust uses Unicode lowercasing.
  - Pretty mode (TTY) approximates comfy-table and owo-colors output; plain mode is the byte-exact target.
  - `zig build run` does not forward arguments (Zig 0.17 removed `b.args`); run `zig-out/bin/psmem_zig` directly for flags.
- Procfs reads use `readerStreaming`, because `/proc` files report size 0 and a size-aware reader returns nothing.
- `zig-out/` and `.zig-cache/` are ignored by `implementations/zig/.gitignore`.

## Checks

Run from `implementations/zig`:

```sh
zig build test
zig build -Doptimize=ReleaseSafe
```

## Maintenance

Keep this file in sync with any change to the package name, binary name, flags, module list, or the Zig version requirement. See the root `AGENTS.md` "Maintaining this file" section.
