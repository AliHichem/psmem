//! Terminal width of stdout. std has no winsize API, so this calls the
//! `TIOCGWINSZ` ioctl directly; that is the only unsafe code in the crate.

use std::io;
use std::os::fd::AsRawFd;
use std::os::raw::{c_int, c_ulong};

/// `TIOCGWINSZ` on Linux (x86, arm, riscv and most other architectures).
const TIOCGWINSZ: c_ulong = 0x5413;

unsafe extern "C" {
    fn ioctl(fd: c_int, request: c_ulong, ...) -> c_int;
}

/// Column count of stdout, or `None` if it is not a terminal or reports no width.
pub fn stdout_width() -> Option<usize> {
    // `struct winsize` is four u16 fields: rows, cols, xpixel, ypixel.
    let mut ws = [0u16; 4];
    let fd = io::stdout().as_raw_fd();
    // SAFETY: TIOCGWINSZ writes exactly one `struct winsize` (4 x u16) through
    // the pointer, and `ws` is a live local of that size and alignment.
    let rc = unsafe { ioctl(fd, TIOCGWINSZ, ws.as_mut_ptr()) };
    let cols = ws[1];
    (rc == 0 && cols != 0).then_some(usize::from(cols))
}
