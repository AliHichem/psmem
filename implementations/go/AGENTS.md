# AGENTS.md: Go (`psmem_go`)

Root `AGENTS.md` covers the launcher, installer, versions, rules.

## Facts

- Module `github.com/hikemu/psmem/implementations/go`, Go 1.27.5 (`go.mod`).
- Version: `version = "0.1.3"` in `main.go`. `-version` prints `psmem_go 0.1.3`.
- Flags (`flag` package): `-n` (default 50, 0 = all), `-p NAME`, `-json`, `-version`. `-h` / `--help`: usage to stderr, exit 0.
- Packages:
  - `main.go`: flags, JSON output, wiring.
  - `internal/parse`: pure `/proc` parsers (tested).
  - `internal/collect`: scan, one goroutine per CPU, merged totals (tested, including a parallel test).
  - `internal/ui`: lipgloss table, bars, colours, terminal detection (`term.go`).
- Dependency: `github.com/charmbracelet/lipgloss` v1.1.1, including `table`.
- `.gitignore`: `/go`, `/psmem_go`.

## Checks

From `implementations/go`:

```sh
gofmt -l .        # must print nothing
go vet ./...
go test ./...
```
