//! Pure parsers for the /proc text formats psmem_zig reads. No I/O, so every
//! format is unit-tested on sample text.

const std = @import("std");

pub const ParseError = error{
    /// The key does not occur in the text.
    Missing,
    /// The key occurs but has no value after it.
    NoValue,
    /// The first field after the key is not an integer.
    BadValue,
};

/// The `Pss:` value in kB from `/proc/<pid>/smaps_rollup`.
pub fn smapsRollupPss(text: []const u8) ParseError!u64 {
    return kbField(text, "Pss:");
}

/// The `MemTotal:` value in kB from `/proc/meminfo`.
pub fn memTotal(text: []const u8) ParseError!u64 {
    return kbField(text, "MemTotal:");
}

/// The process name from `/proc/<pid>/comm` without its trailing newline.
/// The kernel truncates comm to 15 bytes, and names may contain spaces.
pub fn comm(text: []const u8) []const u8 {
    return if (std.mem.endsWith(u8, text, "\n")) text[0 .. text.len - 1] else text;
}

/// Parses the first integer after the first line starting with `key`.
fn kbField(text: []const u8, key: []const u8) ParseError!u64 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, key)) continue;
        var fields = std.mem.tokenizeAny(u8, line[key.len..], " \t\r");
        const value = fields.next() orelse return error.NoValue;
        return std.fmt.parseInt(u64, value, 10) catch error.BadValue;
    }
    return error.Missing;
}

test "pss is the exact Pss line, not a prefix match" {
    const text =
        \\Rss:               52344 kB
        \\Pss:               12345 kB
        \\Pss_Dirty:          1024 kB
        \\Pss_Anon:           8000 kB
        \\
    ;
    try std.testing.expectEqual(@as(u64, 12345), try smapsRollupPss(text));
}

test "pss with only variants present is Missing" {
    const text = "Pss_Anon:  8000 kB\nPss_File:  4000 kB\n";
    try std.testing.expectError(error.Missing, smapsRollupPss(text));
}

test "pss without a value is NoValue" {
    try std.testing.expectError(error.NoValue, smapsRollupPss("Pss:\n"));
}

test "pss with a non-numeric value is BadValue" {
    try std.testing.expectError(error.BadValue, smapsRollupPss("Pss: abc kB\n"));
}

test "meminfo MemTotal is read in kB" {
    const text =
        \\MemTotal:       32684568 kB
        \\MemFree:         1234567 kB
        \\
    ;
    try std.testing.expectEqual(@as(u64, 32_684_568), try memTotal(text));
}

test "meminfo without MemTotal is Missing" {
    try std.testing.expectError(error.Missing, memTotal("MemFree:  1 kB\n"));
}

test "comm strips only the trailing newline" {
    try std.testing.expectEqualStrings("firefox", comm("firefox\n"));
    try std.testing.expectEqualStrings("Isolated Web Co", comm("Isolated Web Co\n"));
    try std.testing.expectEqualStrings("no-newline", comm("no-newline"));
    try std.testing.expectEqualStrings("trailing spaces ", comm("trailing spaces \n"));
}
