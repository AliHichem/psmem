# Routing

Load only the rows your task matches.

TOPIC | FILE | LOAD WHEN
--- | --- | ---
Repo rules, impl table, checks | `AGENTS.md` | always
Layout, data flow, shared contract | `.agent/ARCHITECTURE.md` | adding or moving files, changing the pipeline
Launcher `psmem` | `psmem`; `AGENTS.md` "Launcher" | `impl`, `--version`, `-h`, config
Installer `install.sh` | `AGENTS.md` "Installer" | install, uninstall, preflight, defaults, build
Go impl | `implementations/go/AGENTS.md` | editing `implementations/go`
Rust impl | `implementations/rust/AGENTS.md` | editing `implementations/rust`
Zig impl | `implementations/zig/AGENTS.md` | editing `implementations/zig`
Nim impl | `implementations/nim/AGENTS.md` | editing `implementations/nim`
Blood impl | `implementations/blood/AGENTS.md` | editing `implementations/blood`
Versions, tags | `AGENTS.md` "Versions" | version bump, tagging
User docs | `README.md`, `CHANGELOG.md` | user-visible change
Task runner | `justfile` | `just run`, impl menu
Commits | `AGENTS.md` "Rules" | committing
