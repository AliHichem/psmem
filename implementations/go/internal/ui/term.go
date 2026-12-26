package ui

import (
	"os"
	"syscall"
	"unsafe"
)

// winsize mirrors struct winsize from <sys/ioctl.h>.
type winsize struct {
	Row, Col, Xpixel, Ypixel uint16
}

// termSize returns the window size of f, and false if f is not a terminal.
func termSize(f *os.File) (winsize, bool) {
	var ws winsize
	_, _, errno := syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), syscall.TIOCGWINSZ, uintptr(unsafe.Pointer(&ws)))
	return ws, errno == 0
}

// IsTTY reports whether f is a terminal.
func IsTTY(f *os.File) bool {
	_, ok := termSize(f)
	return ok
}

// TermWidth returns the column count of f, and false if f is not a terminal
// or reports no width.
func TermWidth(f *os.File) (int, bool) {
	ws, ok := termSize(f)
	if !ok || ws.Col == 0 {
		return 0, false
	}
	return int(ws.Col), true
}
