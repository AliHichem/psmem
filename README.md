# psmem

> ⚠️ **Vibe-coded project.** Written in a flow state with AI assistance. Not recommended for people who are sensitive to AI-generated code, or who expect every line to have been hand-typed by a human at 2 a.m.

`psmem` reports how much memory each program uses on Linux, grouped by program name, in the spirit of [`ps_mem`](https://github.com/pixelb/ps_mem). It reads the proportional set size (PSS) from `/proc`, so shared libraries are split fairly between the processes that use them, and it draws the result as a table you can actually read.

This repository holds several implementations of the same tool and a launcher that runs the one you choose:

| Implementation | Binary        | Source                     |
|----------------|---------------|----------------------------|
| Go             | `psmem_go`    | [`implementations/go`](implementations/go) |
| Rust           | `psmem_rust`  | [`implementations/rust`](implementations/rust) |
| Zig            | `psmem_zig`   | [`implementations/zig`](implementations/zig) |
| Nim            | `psmem_nim`   | [`implementations/nim`](implementations/nim) |
| Blood          | `psmem_blood` | [`implementations/blood`](implementations/blood) (pre-alpha toolchain) |
| C              | `psmem_c`     | [`implementations/c`](implementations/c) |
| Odin           | `psmem_odin`  | [`implementations/odin`](implementations/odin) |
| D              | `psmem_d`     | [`implementations/d`](implementations/d) |
| Mojo           | `psmem_mojo`  | [`implementations/mojo`](implementations/mojo) |
| Assembly       | `psmem_asm`   | [`implementations/asm`](implementations/asm) (x86-64 only) |
| C++            | `psmem_cpp`   | [`implementations/cpp`](implementations/cpp) |
| Fortran        | `psmem_fortran` | [`implementations/fortran`](implementations/fortran) |
| Ada            | `psmem_ada`   | [`implementations/ada`](implementations/ada) |

![psmem output](docs/screenshot.webp)

## Install

Requirements: Linux, and the build tool for each implementation you install. Nothing is installed with root, and the installer does not install compilers: it checks every selected tool first and lists all missing ones before it builds anything.

| Implementation | Build tool | Minimum version |
|---|---|---|
| `go` | `go` | 1.27.5 (`go.mod`) |
| `rust` | `cargo` | Rust 1.85 (edition 2024) |
| `zig` | `zig` | 0.17.1 |
| `nim` | `nim` | 2.0 (developed on 2.4.4) |
| `blood` | `blood` | toolchain 0.0.23 (pre-alpha) |
| `c` | `cc` | C11 (developed on GCC 16.2) |
| `odin` | `odin` | dev-2026-12a (rolling nightly tags) |
| `d` | `ldc2` | 1.43.0 (developed on) |
| `mojo` | `mojo` | 1.3.0 (e.g. `uv pip install mojo`) |
| `asm` | `cc` | GNU as, x86-64 Linux only (developed on GCC 16.2) |
| `cpp` | `c++` | C++17 (developed on GCC 16.2) |
| `fortran` | `gfortran` | Fortran 2008 (developed on GCC 16.2) |
| `ada` | `gnatmake` | Ada 2022 (developed on GNAT 16.2) |

```sh
./install.sh
```

The script asks whether to install or uninstall, then which implementation (`go`, `rust`, `zig`, `nim`, `blood`, `c`, `odin`, `d`, `mojo`, `asm`, `cpp`, `fortran`, `ada`, or `all`). On a terminal you pick with the arrow keys (or `jk`); for implementations, `space` toggles each one, `a` or the first `[all]` row selects all, and `Enter` confirms (`q` quits). The menus show each implementation's build tool and whether it is available and already installed, status lines are coloured (`NO_COLOR` disables this), and build output is shown only if a build fails. On a terminal without arrow-key support it falls back to numbered prompts. It can also be driven from arguments:

```sh
./install.sh install all      # build and install every implementation
./install.sh install rust     # install only the Rust implementation
./install.sh install zig nim blood  # install the Zig, Nim, and Blood implementations
./install.sh install c odin d mojo  # install the C, Odin, D, and Mojo implementations
./install.sh install asm cpp fortran ada  # install the Assembly, C++, Fortran, and Ada implementations
./install.sh uninstall go     # remove one implementation
./install.sh uninstall all    # remove everything, including the launcher and config
```

Files go to `~/.local/bin` (override with `PREFIX=/some/dir ./install.sh`). The default implementation is stored in `${XDG_CONFIG_HOME:-~/.config}/psmem/impl`. If `~/.local/bin` is not on your `PATH`, the script prints a note; add it to your shell profile and open a new terminal.

## Usage

```sh
psmem                 # run the default implementation
psmem -n 10           # top 10 programs
psmem -n 0            # every program
psmem -p firefox      # only names containing "firefox" (case-insensitive)
psmem --json          # machine-readable output
psmem -tui            # interactive TUI: q quits, / searches by name, t toggles process tree (Rust implementation only, for now)
```

Defaults can be set in `${XDG_CONFIG_HOME:-~/.config}/psmem/config.toml` (Rust implementation only — the other implementations ignore this file):

```toml
refresh_interval_secs = 5  # TUI refresh interval, default 2
top_n = 10                 # default for -n (0 or negative shows all)
filter = "firefox"         # default for -p
sort = "name"              # presentation order: memory (default), name, or procs
```

In the TUI, `/` opens a search prompt in the bottom status line that filters by program name as you type (on top of any `-p`/config filter), highlighting the matched text in the program names; Enter keeps the filter, Esc clears it, and Backspace edits it. `t` toggles a per-process tree inside the same table (each process under its parent in the PROGRAM column with branch glyphs as `└─ name (pid N)`, ordered by memory, narrowed by the `-p`/config filter and searchable the same way); `j`/`k` move the highlighted selected row and the view scrolls to follow it. `top_n`, `filter`, and `sort` apply in every mode; `refresh_interval_secs` only affects the TUI. The top N are always selected by memory — `sort` only reorders the rows shown (in the table, name order reads top to bottom while memory/procs list smallest first as before). CLI flags override the file when given (`-n`, `-p`, `--sort ORDER`, and `-tui --refresh-interval 5`); `-p ""` clears a configured filter. A malformed config file is an error; unknown keys are rejected so typos cannot silently do nothing.

Launcher commands:

| Command            | Effect                                                        |
|--------------------|---------------------------------------------------------------|
| `psmem impl`       | Show the default implementation and the installed ones.       |
| `psmem impl NAME`  | Make `NAME` (for example `rust`) the default.                 |
| `psmem --version`  | Show the launcher version and the default implementation's version. |
| `psmem --help`     | Show the implementation's help and the launcher commands.     |

Any other arguments are passed to the default implementation. Flags accepted by each implementation are the same; see its README for details.

### Permissions

psmem reads `/proc/<pid>/smaps_rollup`, which the kernel only exposes for processes you own. Other users' processes are skipped, and psmem prints a note with the count. For a complete picture, run the installed binary directly with root, for example `sudo ~/.local/bin/psmem_go`. Running the launcher under `sudo` changes `HOME`, so it cannot find your configured default.

## Development

Each implementation builds and tests on its own:

- Go, from `implementations/go`: `go vet ./... && go test ./...`
- Rust, from `implementations/rust`: `cargo test` and `cargo clippy --all-targets -- -D warnings`
- Zig, from `implementations/zig`: `zig build test`
- Nim, from `implementations/nim`: `just test`
- Blood, from `implementations/blood`: `blood test && blood check && blood lint`
- C, from `implementations/c`: `just test`
- Odin, from `implementations/odin`: `odin test .`
- D, from `implementations/d`: `just test`
- Mojo, from `implementations/mojo`: `just test`
- Assembly, from `implementations/asm`: `just test`
- C++, from `implementations/cpp`: `just test`
- Fortran, from `implementations/fortran`: `just test`
- Ada, from `implementations/ada`: `just test`

To run an implementation from source, `just run zig` at the repository root builds the named implementation's local (dev) binary and runs it (`go`, `rust`, `zig`, `nim`, `blood`, `c`, `odin`, `d`, `mojo`, `asm`, `cpp`, `fortran`, or `ada`); with no name it prompts. Extra arguments are forwarded to the implementation, so `just run rust --tui` and `just run rust --help` work. Each implementation also has its own `just run` in its directory, taking the same extra arguments.

Each implementation has its own version number. The launcher has a separate one, set in the `PSMEM_VERSION` line of `psmem`.

### Benchmarks

`just bench` at the repository root runs the installed `psmem_*` binaries under hyperfine and prints CPU wall time and peak memory for each:

![just bench output](docs/bench.webp)

## Project layout

```
psmem                    launcher: runs the default psmem_<impl>, handles impl/--version/--help
install.sh               build, install, uninstall, and choose the default
implementations/go/      Go implementation (psmem_go)
implementations/rust/    Rust implementation (psmem_rust)
implementations/zig/     Zig implementation (psmem_zig)
implementations/nim/     Nim implementation (psmem_nim)
implementations/blood/   Blood implementation (psmem_blood)
implementations/c/       C implementation (psmem_c)
implementations/odin/    Odin implementation (psmem_odin)
implementations/d/       D implementation (psmem_d)
implementations/mojo/    Mojo implementation (psmem_mojo)
implementations/asm/     Assembly implementation (psmem_asm)
implementations/cpp/     C++ implementation (psmem_cpp)
implementations/fortran/ Fortran implementation (psmem_fortran)
implementations/ada/     Ada implementation (psmem_ada)
justfile                 prompts for an implementation and runs its `run` recipe
docs/screenshot.webp     screenshot used above
docs/bench.webp          `just bench` output used in Development
CHANGELOG.md             launcher and repository changes
```

## License

No license has been chosen yet.
