# AGENTS.md: Go implementation (`psmem_go`)

Read the root `AGENTS.md` first. It covers the launcher, installer, versions, and working rules.

## Facts

- Module: `github.com/hikemu/psmem/implementations/go`. Go `1.27.5` in `go.mod`.
- Binary: `psmem_go`. Built by `install.sh` with `go build -C implementations/go -trimpath -o <bindir>/psmem_go .`
- Version: `version = "0.1.3"` constant in `main.go`. `psmem_go -version` prints `psmem_go 0.1.3`.
- Flags (Go `flag` package): `-n` (default 50, 0 = all), `-p NAME`, `-json`, `-version`. `-h` and `--help` print usage to stderr and exit 0.
- Packages:
  - `main.go`: flags, JSON output, wiring.
  - `internal/parse`: pure parsers for `/proc` text formats (tested).
  - `internal/collect`: `/proc` scan, one goroutine per CPU, merged per-name totals (tested, including a parallel test).
  - `internal/ui`: lipgloss table, bars, colors, terminal detection (`term.go`).
- Dependency: `github.com/charmbracelet/lipgloss` v1.1.1, including its `table` subpackage.
- `.gitignore`: `/go` and `/psmem_go`.

## Checks

Run from `implementations/go`:

```sh
gofmt -l .        # must print nothing
go vet ./...
go test ./...
```

## Maintenance

Keep this file in sync with any change to the module path, binary name, flags, package layout, or the version constant. See the root `AGENTS.md` "Maintaining this file" section.
