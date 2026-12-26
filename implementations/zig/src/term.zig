//! Terminal queries: whether stdout is a TTY and its width.

const std = @import("std");
const Io = std.Io;

/// Columns used when stdout is not a terminal or the size is unknown.
pub const fallback_width = 80;

pub fn isTerminal(io: Io) !bool {
    return std.Io.File.stdout().isTty(io);
}

/// Width of stdout in columns via TIOCGWINSZ, or null if unavailable.
pub fn stdoutWidth() ?usize {
    var ws: std.posix.winsize = undefined;
    const rc = std.os.linux.ioctl(std.posix.STDOUT_FILENO, std.os.linux.T.IOCGWINSZ, @intFromPtr(&ws));
    if (std.posix.errno(rc) != .SUCCESS or ws.col == 0) return null;
    return ws.col;
}
