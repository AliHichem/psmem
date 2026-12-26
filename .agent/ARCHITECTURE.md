# Architecture

## Layout

```
psmem                       launcher (sh)
install.sh                  installer (sh): preflight, build, install, uninstall, default
justfile                    root task runner: `just run [impl]`
AGENTS.md                   repo rules (CLAUDE.md → AGENTS.md)
.agent/ROUTING.md           task → file routing
.agent/ARCHITECTURE.md      this file
README.md                   user docs
CHANGELOG.md                Keep a Changelog
docs/screenshot.png         README screenshot
implementations/<impl>/     one tool per directory; each has AGENTS.md, justfile, .gitignore
```

## Data flow (all implementations)

```
/proc/<pid>/comm            ┐
/proc/<pid>/smaps_rollup    ├─ scan (per pid, read to EOF; caps 64 KiB pid, 1 MiB meminfo)
/proc/meminfo               ┘        │
                                     ▼   (Nim caps reads at 64 KiB per pid file, 1 MiB meminfo; see its AGENTS.md)
                    per-program aggregation (name → procs, PSS sum, skipped count)
                                     │
                          filter (-p) → top N (-n; ≤0 = all) → share %
                                     │
                          ┌──────────┴──────────┐
                     table (render)          JSON (json)
```

Parsers are pure and tested; I/O sits at the scan edge and at the terminal check.

## Launcher and installer

- Launcher: reads `${XDG_CONFIG_HOME:-$HOME/.config}/psmem/impl`, execs `psmem_<name>` next to itself. Implementations are found by glob, not by a list.
- Installer: `IMPLS` list → `preflight` → `build` per impl → install launcher → `pick_default` writes config. Uninstall reverses this and removes the config when no impl remains.
- Both are plain POSIX `sh`. Install prefix defaults to `$HOME/.local`; no sudo.

## Shared contract

- Same flags and defaults across impls (`-n` 50, `-p`, `--json`, `--version`). Per-impl deviations are listed in each impl's `AGENTS.md`.
- Same table and JSON schema, so output can be diffed across impls.
- Read-only: reads `/proc` and terminal size only. No impl spawns processes.

## Module lists

Module-level maps live in each `implementations/<impl>/AGENTS.md` under Facts. They are not repeated here.
