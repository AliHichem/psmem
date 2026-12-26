# AGENTS.md

Read-only Linux tool: per-program PSS from `/proc/<pid>/smaps_rollup`, `comm`, `/proc/meminfo`. Prints a table or JSON. No root for your own processes.

One repo, several implementations of the same tool, plus a launcher and an installer. This file routes; load an implementation's `AGENTS.md` only for the one you touch. `CLAUDE.md` is a symlink to this file.

## Routing

| Task | Read |
|---|---|
| Launcher `psmem` | Launcher below |
| Installer `install.sh`, toolchains | Installer below |
| An implementation | `implementations/<name>/AGENTS.md` |
| Versions, tags | Versions below |
| User docs | `README.md` (user), `CHANGELOG.md` (Keep a Changelog) |
| Task runner | `justfile`: `just run [go\|rust\|zig\|nim\|blood]` runs the named impl's `run`, prompts without a name |
| Screenshot | `docs/screenshot.png` (in README) |

## Implementations

| Name | Status | Binary | Location | Version |
|---|---|---|---|---|
| Go | implemented | `psmem_go` | `implementations/go` | 0.1.3 |
| Rust | implemented | `psmem_rust` | `implementations/rust` | 0.1.3 |
| Zig | implemented | `psmem_zig` | `implementations/zig` | 0.1.0 |
| Nim | implemented | `psmem_nim` | `implementations/nim` | 0.1.0 |
| Blood | implemented (pre-alpha toolchain) | `psmem_blood` | `implementations/blood` | 0.1.0 |

Shared contract: same flags' meaning, same table and JSON schema, so output can be diffed across implementations. Each implementation has its own version, independent of the launcher.

## Launcher: `psmem`

- Version: `PSMEM_VERSION=0.2.0` literal in the script. No VERSION file: the installed copy cannot read repo files.
- Finds its directory with `readlink -f "$0"`, runs `$self_dir/psmem_<name>`. Implementations are found by globbing `psmem_*` next to it; no hardcoded list.
- Default: `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/impl`, one line with the name.
- Missing or invalid config, or default binary absent: dies. No fallback.
- Name validation: `[a-z0-9]+` only (rejects `../x`).
- First-argument commands only:
  - `impl`: prints `default:` and `installed:`.
  - `impl NAME`: validates, checks the binary exists, writes config.
  - `--version`: `psmem 0.2.0`, then `implementation: <name> (<impl --version>)`.
  - `-h` / `--help`: version block, impl `--help` (stderr merged), launcher usage.
- Anything else: `exec` the default impl with the same args (`-n`, `-p`, `--json` pass through).
- `sudo` changes `HOME`, so the config is not found. Document `sudo ~/.local/bin/psmem_go`-style calls instead.

## Installer: `install.sh`

- Usage: `install.sh [install|uninstall] [go|rust|zig|nim|blood|all ...]`. Selections normalized to `IMPLS` order, deduplicated.
- No args: interactive prompts, needs a TTY. Each prompt appears only when its part is missing.
- `IMPLS="go rust zig nim blood"`, hardcoded.
- Install prefix: `PREFIX`, default `$HOME/.local`; binaries to `$PREFIX/bin`. No sudo.
- Preflight: `preflight()` runs before any build in `do_install`. It maps each selected impl to its tool, lists every missing one, exits 1 before creating `$bindir`. The installer never installs compilers.
- Default selection (`pick_default`): keep the config default if installed; else prompt on a TTY when several are installed, else first in `IMPLS` order. Always writes config.
- Uninstall: removes selected binaries. If none remain, also removes `$bindir/psmem`, the config file, and the config dir when empty. Otherwise re-runs default selection.
- Installs launcher as `$bindir/psmem`. Warns when `$bindir` is not on `PATH`.

| Impl | Tool | Minimum | Build (run from the impl dir unless noted) |
|---|---|---|---|
| go | `go` | 1.27.5 (`go.mod`) | `go build -C "$repo/implementations/go" -trimpath -o "$bindir/psmem_go" .` |
| rust | `cargo` | 1.85, edition 2024 | `cargo build --release --locked --manifest-path …/rust/Cargo.toml`, then `install -m 755` of `target/release/psmem_rust` |
| zig | `zig` | 0.17.1 (`build.zig.zon`) | `zig build -Doptimize=ReleaseSafe --prefix "$PREFIX"` |
| nim | `nim` | 2.0 (developed on 2.4.4) | `nim c -d:release --hints:off --nimcache:build/nimcache --out:"$bindir/psmem_nim" src/main.nim` |
| blood | `blood` | toolchain 0.0.23 (pre-alpha) | `blood build -o "$bindir/psmem_blood"` |

Adding an implementation: add to `IMPLS`, add a `preflight()` case and a `build()` case, add to the impl menu (`choose "Implementation" go rust zig nim blood all`), update the table above and the README table. The launcher needs no change.

## Versions and tags

- Launcher `0.2.0`. Impl versions per the table above.
- Go and Rust tags: `v0.1.1`, `v0.1.3` (Go; no `v0.1.2`); `rust-v0.1.1`, `rust-v0.1.2`, `rust-v0.1.3` (Rust history, imported from the former `rsmem` repo).
- Tags are local only. Nothing is pushed.

## Checks

Per-impl checks live in each `implementations/<name>/AGENTS.md`. Shared:

```sh
sh -n psmem install.sh justfile
PREFIX=$(mktemp -d) XDG_CONFIG_HOME=$(mktemp -d) ./install.sh install all   # then exercise launcher and uninstall
```

## Rules

- Commit only your changes: `d = await commit.draft(repo="psmem")`, `d.only(...)`, `d.commit(subject, body)` in the eval `commit` namespace. No `git add`/`git commit`, except merges.
- Do not push.
- Git identity: `hikemu <hikemu@localhost>` (local config).
- Rustup default toolchain is `stable`; `clippy` installed.
- Clean cutover when replacing code: migrate callers, delete obsolete code, no shims.
- `../rsmem` still exists. Deleting it is the user's job.

## Open items

- Zig and Blood (pre-alpha) are implemented; Blood `blood lint` reports one advisory (`join5`, 8 string params), left as is.
- Zig 0.17 removed `b.args`: `zig build run` cannot forward flags; run `zig-out/bin/psmem_zig`.
- No license chosen.

## Maintenance

Update this file and the affected `implementations/<name>/AGENTS.md` in the same change when any of these change: implementation added, removed, renamed, or its status; launcher commands, flags, config path/format, name validation; installer args, prompts, install location, build commands, preflight, default or uninstall rules; module layout; dependencies or toolchain versions; version scheme, tags, or a bump; CLI flags, defaults, JSON schema; privilege model.

Bug fixes and refactors that keep the design need no update. A context file that contradicts the code is a bug: fix it in the same change.
