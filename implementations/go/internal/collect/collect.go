// Package collect scans a proc filesystem and aggregates PSS per program name.
package collect

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"

	"github.com/hikemu/psmem/implementations/go/internal/parse"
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
// and meminfo under procRoot provides the total. Processes are read on one
// goroutine per CPU. Processes that disappear or cannot be read are counted
// in Skipped instead of failing the scan.
func Scan(procRoot string) (Report, error) {
	return scanWith(procRoot, runtime.NumCPU())
}

// scanWith is Scan with an explicit worker count. The report does not depend on it.
func scanWith(procRoot string, workers int) (Report, error) {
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

	var dirs []string
	for _, e := range entries {
		if isPID(e.Name()) {
			dirs = append(dirs, filepath.Join(procRoot, e.Name()))
		}
	}

	part := scanParallel(dirs, workers)

	programs := make([]Program, 0, len(part.byName))
	var used int64
	for _, p := range part.byName {
		programs = append(programs, *p)
		used += p.PSSKB
	}
	sortPrograms(programs)

	return Report{Programs: programs, UsedKB: used, TotalKB: totalKB, Skipped: part.skipped}, nil
}

// partial holds per-name totals and a skip count for a set of processes.
// Partials from disjoint slices merge into the same result as one serial pass.
type partial struct {
	byName  map[string]*Program
	skipped int
}

// scanParallel pulls dirs from a shared counter, one per worker, and merges
// the results. A counter (not static chunks) matters: smaps_rollup cost varies
// hugely per process (browsers have thousands of VMAs), and build order puts
// the expensive processes in one chunk's tail.
func scanParallel(dirs []string, workers int) partial {
	workers = max(1, min(workers, len(dirs)))
	parts := make([]partial, workers)
	var next atomic.Int64
	var wg sync.WaitGroup
	for w := range workers {
		wg.Add(1)
		go func() {
			defer wg.Done()
			part := partial{byName: make(map[string]*Program)}
			for {
				i := next.Add(1) - 1
				if i >= int64(len(dirs)) {
					break
				}
				addProcess(&part, dirs[i])
			}
			parts[w] = part
		}()
	}
	wg.Wait()

	total := partial{byName: make(map[string]*Program)}
	for _, part := range parts {
		total.skipped += part.skipped
		for name, p := range part.byName {
			m := total.byName[name]
			if m == nil {
				m = &Program{Name: name}
				total.byName[name] = m
			}
			m.Procs += p.Procs
			m.PSSKB += p.PSSKB
		}
	}
	return total
}

func scanSlice(dirs []string) partial {
	part := partial{byName: make(map[string]*Program)}
	for _, dir := range dirs {
		addProcess(&part, dir)
	}
	return part
}

func addProcess(part *partial, dir string) {
	name, pss, err := readProcess(dir)
	if errors.Is(err, parse.ErrFieldMissing) || errors.Is(err, syscall.ESRCH) {
		// Kernel threads have no address space (ESRCH, or no Pss line); a
		// process that exited mid-scan is gone. Neither has memory to count.
		return
	}
	if err != nil {
		part.skipped++
		return
	}
	p := part.byName[name]
	if p == nil {
		p = &Program{Name: name}
		part.byName[name] = p
	}
	p.Procs++
	p.PSSKB += pss
}

// readProcess returns the comm name and PSS (kB) for one /proc/<pid> directory.
func readProcess(dir string) (string, int64, error) {
	// smaps_rollup first: a skipped process then costs one failed read.
	rollup, err := os.ReadFile(filepath.Join(dir, "smaps_rollup"))
	if err != nil {
		return "", 0, err
	}
	comm, err := os.ReadFile(filepath.Join(dir, "comm"))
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
