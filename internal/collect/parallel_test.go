package collect

import (
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

// TestWorkerCountDoesNotChangeReport scans the same fake proc tree with one
// worker and with several, and requires identical reports.
func TestWorkerCountDoesNotChangeReport(t *testing.T) {
	root := t.TempDir()
	write := func(rel, text string) {
		t.Helper()
		p := filepath.Join(root, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("meminfo", "MemTotal:  1000 kB\n")
	for pid := 1; pid <= 40; pid++ {
		name := "firefox"
		if pid%3 == 0 {
			name = "sh"
		}
		write(fmt.Sprintf("%d/comm", pid), name+"\n")
		write(fmt.Sprintf("%d/smaps_rollup", pid), fmt.Sprintf("Pss: %d kB\n", pid*10))
	}
	// Unreadable: smaps_rollup is a directory, so reading it fails.
	write("500/comm", "ghost\n")
	if err := os.MkdirAll(filepath.Join(root, "500/smaps_rollup"), 0o755); err != nil {
		t.Fatal(err)
	}

	serial, err := scanWith(root, 1)
	if err != nil {
		t.Fatal(err)
	}
	parallel, err := scanWith(root, 7)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(parallel, serial) {
		t.Fatalf("parallel report differs:\n got %+v\nwant %+v", parallel, serial)
	}
	if serial.Skipped != 1 {
		t.Fatalf("Skipped = %d, want 1", serial.Skipped)
	}
	procs := 0
	for _, p := range serial.Programs {
		procs += p.Procs
	}
	if procs != 40 {
		t.Fatalf("counted %d processes, want 40", procs)
	}
}
