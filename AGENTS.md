# AGENTS.md

Context for agents working in this repository. Read it before changing code. Keep it current (see "Maintaining this file").

## What this is

`psmem` reports memory use per program on Linux: it reads PSS from `/proc/<pid>/smaps_rollup`, `comm`, and `/proc/meminfo`, groups by program name, and prints a table or JSON. The tool is read-only and needs no root for processes you own.

One repository holds several implementations of the same tool and a launcher plus installer that choose among them.

| Name | Status | Binary | Location |
|------|--------|--------|----------|
| Go | implemented | `psmem_go` | `implementations/go` |
| Rust | implemented | `psmem_rust` | `implementations/rust` |
| Zig | implemented | `psmem_zig` | `implementations/zig` |
| Nim | implemented | `psmem_nim` | `implementations/nim` |
| Blood | implemented (pre-alpha toolchain) | `psmem_blood` | `implementations/blood` |

## Layout (tracked files)

```
psmem                      launcher (sh): runs the default psmem_<impl>
install.sh                 installer (sh): build/install/uninstall, sets the default
justfile                   `just run [go|rust|zig|nim|blood]`: runs the named implementation's `run`; prompts when no name is given
AGENTS.md                  this file (CLAUDE.md is a symlink to it)
README.md                  user-facing docs for the whole repo
CHANGELOG.md               launcher and repo changes (Keep a Changelog)
docs/screenshot.png        screenshot used in README.md
implementations/go/        Go implementation, see implementations/go/AGENTS.md
implementations/go/justfile    `run`: `go run .`
implementations/rust/      Rust implementation, see implementations/rust/AGENTS.md
implementations/rust/justfile  `run`: `cargo run --release --locked`
implementations/zig/      Zig implementation, see implementations/zig/AGENTS.md
implementations/zig/justfile   `run`: `zig build run -Doptimize=ReleaseSafe`
implementations/nim/      Nim implementation, see implementations/nim/AGENTS.md
implementations/nim/justfile   `run`: builds `build/psmem_nim` (release) and runs it with the arguments; `test`: runs `tests/test_*.nim`
implementations/blood/    Blood implementation, see implementations/blood/AGENTS.md
implementations/blood/justfile `run`: `blood run`
```

## Launcher: `psmem`

- Single source of its version: `PSMEM_VERSION=0.2.0` literal in the script. The installed copy cannot read repo files, so there is no VERSION file.
- Finds its own directory with `readlink -f "$0"`, then runs `$self_dir/psmem_<name>`. Implementations are discovered by globbing `psmem_*` next to the launcher. The launcher has no hardcoded list.
- Default is read from `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/impl`: one line containing the name.
- Missing or invalid config, or a default whose binary is absent: dies with an error. There is no fallback to another implementation.
- Name validation: `[a-z0-9]+` only. This rejects paths such as `../x`.
- Commands, handled only when they are the first argument:
  - `impl`: show `default:` and `installed:`.
  - `impl NAME`: validate, check the binary exists, write the config.
  - `--version`: `psmem 0.2.0` then `implementation: <name> (<impl --version output>)`.
  - `-h` / `--help`: version block, the implementation's `--help` (stderr merged), then launcher usage.
- Anything else: `exec` the default implementation with the same arguments. `-n`, `-p`, `--json` reach the implementation unchanged.

## Installer: `install.sh`

- Usage: `install.sh [install|uninstall] [go|rust|zig|nim|blood|all ...]`. Selections are normalized to `IMPLS` order and deduplicated.
- With no arguments it asks interactively. It needs a terminal: without one it dies with a usage message. Prompting for the action or the implementation happens only when that part is missing.
- `preflight` runs before any build in `do_install`: it maps each selected implementation to its tool (`go`, `cargo`, `zig`, `nim`, `blood`), lists every missing one, and exits 1 before creating `$bindir`. The installer never installs compilers.
- Minimum toolchains: Go 1.27.5 (`go.mod`), Rust 1.85 with edition 2024 (`cargo`), Zig 0.17.1 (`build.zig.zon`), Nim 2.0, Blood toolchain 0.0.23. Update this list and the README table when one changes.
- `IMPLS="go rust zig nim blood"` is hardcoded. Adding an implementation means: add it to `IMPLS`, add a `preflight()` and a `build()` case, add it to the impl menu (`choose "Implementation" go rust zig nim blood all`), and update the docs. The launcher needs no change.
- Install location: `PREFIX` defaults to `$HOME/.local`, binaries go to `$PREFIX/bin`. No sudo.
- Build commands:
  - Go: `go build -C "$repo/implementations/go" -trimpath -o "$bindir/psmem_go" .`
  - Rust: `cargo build --release --locked --manifest-path "$repo/implementations/rust/Cargo.toml"`, then `install -m 755` of `target/release/psmem_rust`.
  - Zig: `zig build -Doptimize=ReleaseSafe --prefix "$PREFIX"` run from `implementations/zig`; installs `$bindir/psmem_zig` (`zig` 0.17.1 or newer).
  - Nim: `nim c -d:release --out:"$bindir/psmem_nim" src/main.nim` run from `implementations/nim` with `--nimcache` under `implementations/nim/build` (`nim` 2.0 or newer).
  - Blood: `blood build -o "$bindir/psmem_blood"` run from `implementations/blood`.
- Installs the launcher as `$bindir/psmem`. Warns when `$bindir` is not on `PATH`.
- Default selection (`pick_default`): keep the config's default if it is installed. Otherwise prompt on a TTY when more than one is installed, or take the first in `IMPLS` order. Always writes the config.
- Uninstall: removes the selected binaries. If none remain, it also removes `$bindir/psmem`, the config file, and the config directory when empty. Otherwise it re-runs default selection.
- Config directory: `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/`.

## Implementations

Each implementation has its own version, independent of the launcher. Both implement the same output and JSON schema, so they can be diffed against each other.

- **Go** (`implementations/go`): module `github.com/hikemu/psmem/implementations/go`. Flags: `-n` (default 50, 0 = all), `-p`, `-json`, `-version`. Version constant `version = "0.1.3"` in `main.go`. Packages: `internal/parse` (pure parsers, tested), `internal/collect` (scan, one goroutine per CPU, merge), `internal/ui` (render, terminal width). Dependency: lipgloss and its `table` subpackage.
- **Rust** (`implementations/rust`): crate `psmem_rust` 0.1.3, edition 2024, Rust 1.85 or newer. Flags (clap): `-n` (default 50, 0 = all), `-p`, `--json`, `--version`. Modules: `main.rs`, `parse.rs`, `collect.rs`, `json.rs`, `render.rs`, `term.rs`. It imports no `std::process::Command`. `Cargo.lock` is committed; build with `--locked`.

## Versions and tags

- Launcher `0.2.0` (`psmem`); Go `0.1.3`; Rust `0.1.3`; Zig `0.1.0`; Nim `0.1.0`; Blood `0.1.0`.
- Git tags: `v0.1.1` and `v0.1.3` are Go-implementation releases (there is no `v0.1.2`). `rust-v0.1.1`, `rust-v0.1.2`, `rust-v0.1.3` are the imported rsmem history.
- Tags exist locally only. Nothing has been pushed.

## History

- `52b228d` psmem 0.1.3 (last standalone Go repo state).
- `b687c8d` Go moved to `implementations/go`.
- `182e53f` rsmem history merged as `implementations/rust`. Done with `git merge -s ours --no-commit --allow-unrelated-histories` and then `git read-tree --prefix=implementations/rust/`. Old rsmem paths sit at the repo root, so `git log -- implementations/rust` shows only the merge and later commits. Follow the merge's second parent for the old rsmem history.
- `8b6db80` Rust binary renamed to `psmem_rust`; `--version` added.
- `39c9f9f` launcher and installer; root `.gitignore` removed, `implementations/go/.gitignore` added.
- `102ee0e` docs and 0.2.0 changelog.

## Working rules for this repo

- Commit only your own changes. In this environment, use the eval `commit` namespace: `d = await commit.draft(repo="psmem")`, then `d.only(...)`, then `d.commit(subject, body)`. Do not use `git add` or `git commit` directly, except for merges.
- Do not push. There is no remote push in scope.
- Git identity for this repo is `hikemu <hikemu@localhost>` (local config). The old rsmem repo used `rsmem dev`.
- Rust toolchain: rustup default is `stable`, set in this environment. The `clippy` component is installed.
- The old rsmem repo at `../rsmem` still exists. Its deletion is the user's job, not the agent's.

## Verification commands

- Go, from `implementations/go`: `gofmt -l .` (empty), `go vet ./...`, `go test ./...`.
- Rust, from `implementations/rust`: `cargo test`, `cargo clippy --all-targets -- -D warnings`, `cargo build --release --locked`.
- Launcher and installer: `sh -n psmem install.sh`. For behavior, install into a temp dir: `PREFIX=$(mktemp -d) XDG_CONFIG_HOME=$(mktemp -d) ./install.sh install all`, then exercise the launcher commands and `uninstall`.

## Open items

- Blood is pre-alpha: its toolchain is `0.0.23`, and `blood lint` reports one advisory (`join5`, 8 string parameters) that is left as is.
- Zig 0.17 removed `b.args`, so `zig build run` cannot forward flags; run `zig-out/bin/psmem_zig` directly.
- No license chosen: "No license has been chosen yet."
- Launcher-under-sudo does not work by design: `sudo` changes `HOME`, so the config is not found. Document `sudo ~/.local/bin/psmem_go` style invocations instead.

## Maintaining this file

Update this file in the same change whenever the architecture or design changes. Treat these as design changes:

- adding, removing, or renaming an implementation or binary, or changing its status;
- launcher commands, flags it handles, config file path or format, or name validation;
- installer prompts, arguments, install location, build commands, or default-selection and uninstall rules;
- module or package layout, or the list of source files;
- dependencies, toolchain or language version requirements;
- version scheme, tag naming, or a version bump;
- CLI flags, defaults, or the JSON schema;
- privilege or permission model.

Bug fixes and internal refactors that keep the design do not need an update. Also keep the per-implementation `AGENTS.md` files in sync with the sections they cover. When this file and the code disagree, fix the file in the same change.
