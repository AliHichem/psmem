# psmem

> ⚠️ **Vibe-coded project.** Written in a flow state with AI assistance. Not recommended for people who are sensitive to AI-generated code, or who expect every line to have been hand-typed by a human at 2 a.m.

`psmem` reports how much memory each program uses on Linux, grouped by program name, in the spirit of [`ps_mem`](https://github.com/pixelb/ps_mem). It reads the proportional set size (PSS) from `/proc`, so shared libraries are split fairly between the processes that use them, and it draws the result as a table you can actually read.

![psmem output](docs/screenshot.png)

## Features

- Per-program totals: process count, memory in human units, a share bar scaled to the largest program, and a percentage.
- Colors by share: green below 10%, yellow from 10% to 25%, red above 25%.
- Read-only. No network access, no `os/exec`, and no dependencies beyond [lipgloss](https://github.com/charmbracelet/lipgloss) and its `table` subpackage.
- Plain output when stdout is not a terminal or `NO_COLOR` is set, so it works in pipes and scripts.
- `--json` output for scripting.

## Build from source

Requirements: Linux and the Go toolchain version named in `go.mod`. The project uses only the Go standard library plus lipgloss, which `go` downloads on first build.

```bash
git clone <your-repo-url> psmem
cd psmem

# build a binary in the current directory
go build -o psmem .

# or install into $(go env GOPATH)/bin (usually ~/go/bin)
go install .
```

`go install` puts the binary in `$(go env GOBIN)`, or `~/go/bin` when `GOBIN` is unset. To run `psmem` from any terminal, that directory must be on your `PATH`. If `psmem` reports `command not found`:

- Run `rehash` (zsh) or `hash -r` (bash) once, or open a new terminal. The shell may have cached the old lookup.
- Otherwise add this to your shell profile (`~/.zshrc` or `~/.bashrc`) and open a new terminal:

  ```sh
  export PATH="$HOME/go/bin:$PATH"
  ```

Run the tests:

```bash
go test ./...
```

## Usage

```bash
./psmem                 # top 50 programs
./psmem -n 10           # top 10
./psmem -n 0            # every program
./psmem -p firefox      # only names containing "firefox" (case-insensitive)
./psmem --json          # machine-readable output
```

Flags:

| Flag     | Default | Meaning                                              |
|----------|---------|------------------------------------------------------|
| `-n N`   | `50`    | Show the top N programs. `0` shows all.              |
| `-p NAME`| none    | Keep only programs whose name contains `NAME`.       |
| `--json` | off     | Print JSON instead of a table.                       |

### Permissions

psmem reads `/proc/<pid>/smaps_rollup`, which the kernel only exposes for processes you own. Other users' processes are skipped, and psmem prints a note with the count. Run `sudo ./psmem` for a complete picture.

## Project layout

```
main.go                  CLI flags, JSON output, wiring
internal/parse/          pure parsers for /proc text formats (tested)
internal/collect/        /proc scanning and per-program aggregation (tested)
internal/ui/             lipgloss table rendering and terminal detection
docs/screenshot.png      screenshot used above
```

## License

No license has been chosen yet.
