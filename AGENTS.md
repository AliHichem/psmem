# AGENTS.md

Read-only Linux tool: per-program PSS from `/proc`. Repo holds five implementations, a launcher, and an installer. Routing: `.agent/ROUTING.md`. Design: `.agent/ARCHITECTURE.md`. Load `implementations/<name>/AGENTS.md` only for the one you touch. `CLAUDE.md` is a symlink to this file.

## Implementations

| Name | Status | Binary | Location | Version |
|---|---|---|---|---|
| Go | implemented | `psmem_go` | `implementations/go` | 0.1.3 |
| Rust | implemented | `psmem_rust` | `implementations/rust` | 0.1.3 |
| Zig | implemented | `psmem_zig` | `implementations/zig` | 0.1.0 |
| Nim | implemented | `psmem_nim` | `implementations/nim` | 0.1.0 |
|Blood|implemented (pre-alpha toolchain)|`psmem_blood`|`implementations/blood`|0.1.0|
|C|implemented|`psmem_c`|`implementations/c`|0.1.0|
|Odin|implemented|`psmem_odin`|`implementations/odin`|0.1.0|
|D|implemented|`psmem_d`|`implementations/d`|0.1.0|
|Mojo|implemented|`psmem_mojo`|`implementations/mojo`|0.1.0|
|Assembly|implemented (x86-64 only)|`psmem_asm`|`implementations/asm`|0.1.0|
|C++|implemented|`psmem_cpp`|`implementations/cpp`|0.1.0|
|Fortran|implemented|`psmem_fortran`|`implementations/fortran`|0.1.0|
|Ada|implemented|`psmem_ada`|`implementations/ada`|0.1.0|

Same flags, table, and JSON schema across impls. Impl versions are independent of the launcher (`0.7.0`).

## Versions and tags

- Go tags: `v0.1.0`–`v0.1.3`; project/launcher tags: `v0.2.0`–`v0.6.8` (minors at era starts, patches at later clusters within the era); Rust tags: `rust-v0.1.0`–`rust-v0.1.3` (Rust history from the former `rsmem` repo, merged in the multi-implementation restructure).
- Tags are local only. Nothing is pushed.
- History was rewritten (2026-12-28; backups at `backup/pre-version-history`, `backup/pre-split-0.3-history`, and `backup/pre-patch-split-history`) so every commit carries its era's `CHANGELOG.md` state and launcher/impl version. Release: bump `PSMEM_VERSION` in `psmem` (the launcher version source), add a dated `CHANGELOG.md` entry in the same change, tag `v<version>` at the release commit. Pre-1.0: minor bump for features, patch for fixes. Future releases add their entry normally, no further rewrite.

## Checks

```sh
sh -n psmem install.sh justfile
PREFIX=$(mktemp -d) XDG_CONFIG_HOME=$(mktemp -d) ./install.sh install all   # then exercise launcher and uninstall
```

Per-impl checks are in each `implementations/<name>/AGENTS.md`.

## Rules

- Commit only your changes: `d = await commit.draft(repo="psmem")`, `d.only(...)`, `d.commit(subject, body)` (eval `commit` namespace). No `git add`/`git commit`, except merges.
- Do not push. Git identity: `hikemu <hikemu@localhost>`.
- Rustup default is `stable`; `clippy` installed.
- Clean cutover when replacing code: migrate callers, delete obsolete code, no shims.
- `../rsmem` is the user's to delete.

## Open items

- Blood `blood lint` advisory `join5` (8 string params), left as is.
- Blood scan is serial (no thread primitive in stdlib 0.0.23): ~4x wall time of the parallel impls on process-heavy hosts. Revisit if Blood gains threads.
- Mojo scan is serial: Mojo 1.3 has no public thread API (only private pthread FFI in `std.sys.libc._pthread`), so ~5x wall time of the parallel impls, like Blood. Revisit if Mojo gains threads.
- Zig 0.17 removed `b.args`: `zig build run` cannot forward flags; run `zig-out/bin/psmem_zig`.
- No license chosen.

## Maintenance

Update this file, `.agent/*.md`, and the affected impl `AGENTS.md` in the same change when you alter: impl added, removed, renamed, or its status; launcher commands, flags, config, or name validation; installer args, prompts, install location, build commands, preflight, default, or uninstall; module layout; toolchain versions; version or tag scheme; CLI flags, defaults, or JSON schema; privilege model. Refactors that keep the design need no update. A context file that contradicts the code is a bug.
