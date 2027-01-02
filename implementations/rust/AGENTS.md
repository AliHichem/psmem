# AGENTS.md: Rust (`psmem_rust`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Crate `psmem_rust` 0.1.3, edition 2024, Rust 1.85+. `Cargo.lock` committed; build `--locked`.
- Version from `Cargo.toml` via clap. `--version` prints `psmem_rust 0.1.3`.
- Flags (clap derive): `-n` (default from config `top_n`, else 50; 0 = all; negatives accepted), `-p NAME`, `--json`, `--version`, `-t`/`--tui` (also accepts `-tui`; Rust-only prototype, conflicts with `--json`), `--refresh-interval SECS` (requires `--tui`), `--sort ORDER` (`memory`|`name`|`procs`).
- Modules (`src/`):
  - `main.rs`: CLI, output selection, wiring.
  - `parse.rs`: pure `/proc` parsers (tested; includes `stat` ppid).
  - `collect.rs`: scan and per-program aggregation (tested); `scan_processes` for the TUI tree (pid/ppid/name/PSS per process, parallel).
  - `json.rs`: shared JSON schema (tested).
  - `render.rs`: comfy-table, bars, colours, units (tested).
  - `term.rs`: width via `TIOCGWINSZ`.
  - `tui.rs`: ratatui alternate-screen UI reusing `render` output (ANSI via ansi-to-tui); `q`/Esc/Ctrl-C quits, rows capped to terminal height. `/` opens search mode filtering by program name live (typing edits, Enter keeps the filter, Esc clears it, Backspace edits; query persists across refreshes on top of the `-p`/config filter). While searching, the bottom status line shows the plain query prompt and match count; matched text in program names is highlighted in the rows (yellow bold, or reversed video under NO_COLOR). `t` toggles a per-process tree rendered as rows in the same table (depth-first, roots/children by PSS descending, PROGRAM column shows branch prefixes (`└─ `/`├─ `/`│`) + `name (pid N)`, PROCS=1, scrollable window with title/header pinned; the `-p`/config filter and search both narrow it, keeping matches plus ancestors; `j`/`k`/arrows/PgUp/PgDn move a selected row (purple background in pretty mode, reversed when plain) and the scroll window follows it; matched text stays substring-highlighted). Requires a TTY on stdin and stdout.
  - `config.rs`: TOML user config at `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/config.toml`, read in every mode (Rust only; other impls ignore the file). Missing file = defaults; malformed/unknown key/invalid value is an error. Keys: `refresh_interval_secs` (default 2, TUI only in effect), `top_n`, `filter`, `sort` (`memory` default). CLI flags override each key.
- Dependencies: ansi-to-tui, clap, comfy-table (custom_styling), crossterm, owo-colors, ratatui, serde, serde_json (raw_value), toml.
- Imports no `std::process::Command`.
- Lints: clippy `all` at warn; `-D warnings` in checks.
- `target/` ignored by `.gitignore`.

## Checks

From `implementations/rust`:

```sh
cargo test
cargo clippy --all-targets -- -D warnings
cargo build --release --locked
```

Known flaky: `cargo test` can fail under parallelism. `FakeProc::new(tag)` names dirs `psmem_rust-<pid>-<tag>`, but `fixture()` always passes `"scan"`, so parallel tests delete each other's fixtures (`src/collect.rs`, `fixture()` ~line 281). Affected: `scan_aggregates_by_name_and_counts_skips`, `filter_recomputes_used_and_keeps_total_and_skipped`, sometimes `top_zero_means_all_and_share_is_relative_to_used`. Fix: pass the tag through `fixture()`.
