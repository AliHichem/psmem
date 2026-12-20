// Package collect scans a proc filesystem and aggregates PSS per program name.
package collect

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"syscall"

	"github.com/hikemu/psmem/internal/parse"
)

// Program is the aggregate memory footprint of all processes sharing a name.
type Program struct {
	Name  string `json:"name"`
	Procs int    `json:"procs"`
	PSSKB int64  `json:"pss_kb"`
}

// Report is the result of one scan. Programs are sorted by PSS descending.
type Report struct {
	Programs []Program
	UsedKB   int64 // sum of PSS over Programs
	TotalKB  int64 // MemTotal from meminfo
	Skipped  int   // processes that vanished or could not be read
}

// Scan reads procRoot (normally "/proc"): every numeric entry is a process,
// and meminfo under procRoot provides the total. Processes that disappear or
// cannot be read are counted in Skipped instead of failing the scan.
func Scan(procRoot string) (Report, error) {
	meminfo, err := os.ReadFile(filepath.Join(procRoot, "meminfo"))
	if err != nil {
		return Report{}, fmt.Errorf("read meminfo: %w", err)
	}
	totalKB, err := parse.MemTotal(string(meminfo))
	if err != nil {
		return Report{}, fmt.Errorf("parse meminfo: %w", err)
	}

	entries, err := os.ReadDir(procRoot)
	if err != nil {
		return Report{}, fmt.Errorf("read proc dir: %w", err)
	}

	byName := make(map[string]*Program)
	var skipped int
	for _, e := range entries {
		if !isPID(e.Name()) {
			continue
		}
		name, pss, err := readProcess(filepath.Join(procRoot, e.Name()))
		if errors.Is(err, parse.ErrFieldMissing) || errors.Is(err, syscall.ESRCH) {
			// Kernel threads have no address space (ESRCH, or no Pss line); a
			// process that exited mid-scan is gone. Neither has memory to count.
			continue
		}
		if err != nil {
			skipped++
			continue
		}
		p := byName[name]
		if p == nil {
			p = &Program{Name: name}
			byName[name] = p
		}
		p.Procs++
		p.PSSKB += pss
	}

	programs := make([]Program, 0, len(byName))
	var used int64
	for _, p := range byName {
		programs = append(programs, *p)
		used += p.PSSKB
	}
	sortPrograms(programs)

	return Report{Programs: programs, UsedKB: used, TotalKB: totalKB, Skipped: skipped}, nil
}

// readProcess returns the comm name and PSS (kB) for one /proc/<pid> directory.
func readProcess(dir string) (string, int64, error) {
	comm, err := os.ReadFile(filepath.Join(dir, "comm"))
	if err != nil {
		return "", 0, err
	}
	rollup, err := os.ReadFile(filepath.Join(dir, "smaps_rollup"))
	if err != nil {
		return "", 0, err
	}
	pss, err := parse.SmapsRollupPSS(string(rollup))
	if err != nil {
		return "", 0, err
	}
	return parse.Comm(string(comm)), pss, nil
}

// Top returns the first n programs, or all of them when n <= 0.
func (r Report) Top(n int) []Program {
	if n <= 0 || n > len(r.Programs) {
		return r.Programs
	}
	return r.Programs[:n]
}

// Share returns p's percentage of UsedKB, or 0 when nothing is used.
func (r Report) Share(p Program) float64 {
	if r.UsedKB == 0 {
		return 0
	}
	return float64(p.PSSKB) * 100 / float64(r.UsedKB)
}

// Filter keeps programs whose name contains sub (case-insensitive) and
// recomputes UsedKB over the kept set. TotalKB and Skipped are unchanged.
func (r Report) Filter(sub string) Report {
	needle := strings.ToLower(sub)
	out := Report{TotalKB: r.TotalKB, Skipped: r.Skipped}
	for _, p := range r.Programs {
		if strings.Contains(strings.ToLower(p.Name), needle) {
			out.Programs = append(out.Programs, p)
			out.UsedKB += p.PSSKB
		}
	}
	return out
}

func sortPrograms(ps []Program) {
	sort.Slice(ps, func(i, j int) bool {
		if ps[i].PSSKB != ps[j].PSSKB {
			return ps[i].PSSKB > ps[j].PSSKB
		}
		return ps[i].Name < ps[j].Name
	})
}

func isPID(name string) bool {
	if name == "" {
		return false
	}
	for _, c := range name {
		if c < '0' || c > '9' {
			return false
		}
	}
	return true
}
