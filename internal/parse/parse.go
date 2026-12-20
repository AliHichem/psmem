// Package parse holds pure parsers for the /proc text formats psmem reads.
// It performs no I/O so every format can be unit-tested on sample text.
package parse

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// ErrFieldMissing is returned when the requested key is absent from the text.
var ErrFieldMissing = errors.New("field missing")

// SmapsRollupPSS returns the "Pss:" value in kB from /proc/<pid>/smaps_rollup.
func SmapsRollupPSS(text string) (int64, error) {
	return kbField(text, "Pss:")
}

// MemTotal returns the "MemTotal:" value in kB from /proc/meminfo.
func MemTotal(text string) (int64, error) {
	return kbField(text, "MemTotal:")
}

// Comm returns the process name from /proc/<pid>/comm, minus the trailing newline.
// The kernel truncates comm to 15 bytes; names may contain spaces.
func Comm(text string) string {
	return strings.TrimSuffix(text, "\n")
}

// kbField finds the first line starting with key and parses its first
// whitespace-separated field as an integer (the kB value).
func kbField(text, key string) (int64, error) {
	for _, line := range strings.Split(text, "\n") {
		rest, ok := strings.CutPrefix(line, key)
		if !ok {
			continue
		}
		fields := strings.Fields(rest)
		if len(fields) == 0 {
			return 0, fmt.Errorf("%s: no value", key)
		}
		v, err := strconv.ParseInt(fields[0], 10, 64)
		if err != nil {
			return 0, fmt.Errorf("%s: %w", key, err)
		}
		return v, nil
	}
	return 0, fmt.Errorf("%s: %w", key, ErrFieldMissing)
}
