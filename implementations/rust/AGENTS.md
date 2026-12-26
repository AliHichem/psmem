# AGENTS.md: Rust implementation (`psmem_rust`)

Read the root `AGENTS.md` first. It covers the launcher, installer, versions, and working rules.

## Facts

- Crate: `psmem_rust` 0.1.3 (`Cargo.toml`), edition 2024, Rust 1.85 or newer.
- Binary: `psmem_rust`. Built by `install.sh` with `cargo build --release --locked --manifest-path implementations/rust/Cargo.toml`, then installed from `target/release/psmem_rust`.
- Version: from `Cargo.toml` via clap's `version` attribute. `psmem_rust --version` prints `psmem_rust 0.1.3`.
- Flags (clap derive): `-n` (default 50, 0 = all, negative allowed by parser), `-p NAME`, `--json`, `--version`.
- Modules:
  - `main.rs`: CLI, output selection, wiring.
  - `parse.rs`: pure parsers for `/proc` text formats (tested).
  - `collect.rs`: `/proc` scan and per-program aggregation (tested).
  - `json.rs`: JSON output with the shared schema (tested).
  - `render.rs`: comfy-table rendering, bars, colors, units (tested).
  - `term.rs`: terminal width via `TIOCGWINSZ`.
- Dependencies: clap, comfy-table (custom_styling), owo-colors, serde, serde_json (raw_value). `Cargo.lock` is committed.
- Read-only: reads `/proc` and the terminal size only. It spawns no processes.
- Lints: clippy `all` at warn, promoted to errors by the check command below.
- `target/` is ignored by `implementations/rust/.gitignore`.
- History: imported from the former `rsmem` repo as `implementations/rust`. Its tags are `rust-v0.1.1`, `rust-v0.1.2`, `rust-v0.1.3`.

## Checks

Run from `implementations/rust`:

```sh
cargo test
cargo clippy --all-targets -- -D warnings
cargo build --release --locked
```

The rustup default toolchain is `stable` in this environment, and the `clippy` component is installed.

## Maintenance

Keep this file in sync with any change to the crate name, binary name, flags, module list, dependencies, or the Rust version requirement. See the root `AGENTS.md` "Maintaining this file" section.
