package parse

import (
	"errors"
	"testing"
)

const sampleRollup = `00400000-7ffd1c1f8000 ---p 00000000 00:00 0                              [rollup]
Rss:                 9120 kB
Pss:                 4321 kB
Pss_Dirty:            120 kB
Shared_Clean:        800 kB
Anonymous:          1200 kB
`

const sampleMeminfo = `MemTotal:       16318816 kB
MemFree:         1234567 kB
MemAvailable:    9876543 kB
`

func TestSmapsRollupPSS(t *testing.T) {
	got, err := SmapsRollupPSS(sampleRollup)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if got != 4321 {
		t.Fatalf("got %d, want 4321 (must not match Pss_Dirty)", got)
	}
}

func TestSmapsRollupPSSMissing(t *testing.T) {
	_, err := SmapsRollupPSS("Rss: 10 kB\n")
	if !errors.Is(err, ErrFieldMissing) {
		t.Fatalf("got %v, want ErrFieldMissing", err)
	}
}

func TestSmapsRollupPSSMalformed(t *testing.T) {
	if _, err := SmapsRollupPSS("Pss: abc kB\n"); err == nil {
		t.Fatal("expected error for non-numeric value")
	}
	if _, err := SmapsRollupPSS("Pss:\n"); err == nil {
		t.Fatal("expected error for empty value")
	}
}

func TestMemTotal(t *testing.T) {
	got, err := MemTotal(sampleMeminfo)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if got != 16318816 {
		t.Fatalf("got %d, want 16318816", got)
	}
}

func TestMemTotalMissing(t *testing.T) {
	if _, err := MemTotal("MemFree: 1 kB\n"); !errors.Is(err, ErrFieldMissing) {
		t.Fatalf("got %v, want ErrFieldMissing", err)
	}
}

func TestComm(t *testing.T) {
	cases := map[string]string{
		"bash\n":             "bash",
		"Web Content\n":      "Web Content",
		"kworker/u16:3-ev\n": "kworker/u16:3-ev",
		"":                   "",
	}
	for in, want := range cases {
		if got := Comm(in); got != want {
			t.Errorf("Comm(%q) = %q, want %q", in, got, want)
		}
	}
}
