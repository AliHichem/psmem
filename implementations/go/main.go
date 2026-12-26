// Command psmem_go reports memory (PSS) per program name on Linux, read-only,
// from /proc.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"

	"github.com/hikemu/psmem/implementations/go/internal/collect"
	"github.com/hikemu/psmem/implementations/go/internal/ui"
)

const (
	defaultWidth = 80
	version      = "0.1.3"
)

type jsonProgram struct {
	Name         string  `json:"name"`
	Procs        int     `json:"procs"`
	PSSKB        int64   `json:"pss_kb"`
	SharePercent float64 `json:"share_percent"`
}

type jsonReport struct {
	TotalKB      int64         `json:"total_kb"`
	UsedKB       int64         `json:"used_kb"`
	ProgramCount int           `json:"program_count"`
	Skipped      int           `json:"skipped"`
	Programs     []jsonProgram `json:"programs"`
}

func main() {
	top := flag.Int("n", 50, "show the top N programs (0 shows all)")
	filter := flag.String("p", "", "only programs whose name contains this (case-insensitive)")
	asJSON := flag.Bool("json", false, "print JSON instead of a table")
	showVersion := flag.Bool("version", false, "print the version and exit")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: psmem_go [-n N] [-p NAME] [--json] [--version]")
		flag.PrintDefaults()
	}
	flag.Parse()

	if *showVersion {
		fmt.Println("psmem_go", version)
		return
	}

	rep, err := collect.Scan("/proc")
	if err != nil {
		fmt.Fprintln(os.Stderr, "psmem_go:", err)
		os.Exit(1)
	}
	if *filter != "" {
		rep = rep.Filter(*filter)
	}

	if *asJSON {
		if err := writeJSON(os.Stdout, rep, *top); err != nil {
			fmt.Fprintln(os.Stderr, "psmem_go:", err)
			os.Exit(1)
		}
		return
	}

	pretty := ui.IsTTY(os.Stdout) && !noColor()
	width, ok := ui.TermWidth(os.Stdout)
	if !ok {
		width = defaultWidth
	}
	fmt.Println(ui.Render(rep, ui.Options{Top: *top, Width: width, Pretty: pretty}))
	if note := ui.Footer(rep); note != "" && os.Geteuid() != 0 {
		fmt.Println(note)
	}
}

// noColor follows https://no-color.org: any non-empty NO_COLOR disables color.
func noColor() bool {
	v, set := os.LookupEnv("NO_COLOR")
	return set && v != ""
}

func writeJSON(w io.Writer, rep collect.Report, top int) error {
	out := jsonReport{
		TotalKB:      rep.TotalKB,
		UsedKB:       rep.UsedKB,
		ProgramCount: len(rep.Programs),
		Skipped:      rep.Skipped,
		Programs:     []jsonProgram{},
	}
	for _, p := range rep.Top(top) {
		out.Programs = append(out.Programs, jsonProgram{
			Name:         p.Name,
			Procs:        p.Procs,
			PSSKB:        p.PSSKB,
			SharePercent: rep.Share(p),
		})
	}
	enc := json.NewEncoder(w)
	enc.SetIndent("", "  ")
	return enc.Encode(out)
}
