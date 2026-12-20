package collect

import (
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

func writeFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func addProc(t *testing.T, root, pid, comm string, pssKB int) {
	t.Helper()
	dir := filepath.Join(root, pid)
	writeFile(t, filepath.Join(dir, "comm"), comm+"\n")
	writeFile(t, filepath.Join(dir, "smaps_rollup"), "Rss: 1 kB\nPss: "+strconv.Itoa(pssKB)+" kB\n")
}

func TestScanAggregatesAndSkips(t *testing.T) {
	root := t.TempDir()
	writeFile(t, filepath.Join(root, "meminfo"), "MemTotal: 1000 kB\n")
	addProc(t, root, "100", "firefox", 300)
	addProc(t, root, "101", "firefox", 200)
	addProc(t, root, "102", "bash", 50)
	// Unreadable: comm present but smaps_rollup missing -> skipped.
	writeFile(t, filepath.Join(root, "103", "comm"), "ghost\n")
	// Non-PID entries are ignored entirely.
	writeFile(t, filepath.Join(root, "self", "comm"), "me\n")

	rep, err := Scan(root)
	if err != nil {
		t.Fatalf("Scan: %v", err)
	}
	if rep.TotalKB != 1000 {
		t.Errorf("TotalKB = %d, want 1000", rep.TotalKB)
	}
	if rep.UsedKB != 550 {
		t.Errorf("UsedKB = %d, want 550", rep.UsedKB)
	}
	if rep.Skipped != 1 {
		t.Errorf("Skipped = %d, want 1", rep.Skipped)
	}
	if len(rep.Programs) != 2 {
		t.Fatalf("len(Programs) = %d, want 2", len(rep.Programs))
	}
	fx := rep.Programs[0]
	if fx.Name != "firefox" || fx.Procs != 2 || fx.PSSKB != 500 {
		t.Errorf("firefox aggregate = %+v", fx)
	}
	if rep.Programs[1].Name != "bash" {
		t.Errorf("second program = %q, want bash", rep.Programs[1].Name)
	}
}

func TestFilterIsCaseInsensitiveAndRecomputesUsed(t *testing.T) {
	rep := Report{
		Programs: []Program{{Name: "Firefox", PSSKB: 500}, {Name: "bash", PSSKB: 50}},
		UsedKB:   550,
		TotalKB:  1000,
		Skipped:  2,
	}
	got := rep.Filter("FIRE")
	if len(got.Programs) != 1 || got.Programs[0].Name != "Firefox" {
		t.Fatalf("Filter kept %+v", got.Programs)
	}
	if got.UsedKB != 500 || got.TotalKB != 1000 || got.Skipped != 2 {
		t.Errorf("Filter totals = used %d total %d skipped %d", got.UsedKB, got.TotalKB, got.Skipped)
	}
}
