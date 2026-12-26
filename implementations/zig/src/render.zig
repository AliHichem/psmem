//! Table rendering: plain (byte layout matches the Rust output) and pretty
//! (bordered, colored; an approximation of the Rust comfy-table output).

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const collect = @import("collect.zig");

pub const Options = struct {
    /// Rows to show, 0 for all.
    top: usize,
    /// Terminal width in columns; the bar column fills what is left.
    width: usize,
    pretty: bool,
};

const name_max = 32;
const bar_min = 10;
const bar_max = 60;
const bar_header = "SHARE";
const pct_header = "USE%";

const green = "\x1b[32m";
const yellow = "\x1b[33m";
const red = "\x1b[31m";
const dim = "\x1b[90m";
const reset = "\x1b[0m";

/// Renders the table for `rep`, title line first, each line ending in a newline.
pub fn table(arena: Allocator, rep: collect.Report, opt: Options) ![]const u8 {
    const shown = rep.top(opt.top);
    const rows_len = shown.len;

    // Widths are content-based, headers included, as in comfy-table.
    var name_w: usize = "PROGRAM".len;
    var procs_w: usize = "PROCS".len;
    var mem_w: usize = "MEMORY".len;
    var max_pss: u64 = 1;
    for (shown) |p| {
        name_w = @max(name_w, @min(charCount(p.name), name_max));
        procs_w = @max(procs_w, digits(p.procs));
        const mem = try formatKb(arena, p.pss_kb);
        mem_w = @max(mem_w, mem.len);
        max_pss = @max(max_pss, p.pss_kb);
    }
    const pct_w: usize = if (rows_len == 0) pct_header.len else 6;
    // Rust's fixed budget: name + procs + mem + separators + pct.
    const fixed = name_w + procs_w + mem_w + 6 + pct_w + 4;
    const bar_w: usize = if (rows_len == 0)
        bar_header.len
    else
        std.math.clamp(opt.width -| fixed, bar_min, bar_max);

    var aw: Io.Writer.Allocating = .init(arena);
    const w = &aw.writer;

    const title = try std.fmt.allocPrint(arena, "{d} program{s} \u{00B7} {s} used \u{00B7} {s} total", .{
        rep.programs.len,
        if (rep.programs.len == 1) "" else "s",
        try formatKb(arena, rep.used_kb),
        try formatKb(arena, rep.total_kb),
    });
    try w.print("{s}\n", .{title});
    try writeHeader(w, name_w, procs_w, mem_w, bar_w, pct_w);
    // Rows are printed smallest to largest, so the biggest sits at the bottom.
    var i: usize = rows_len;
    while (i > 0) {
        i -= 1;
        const p = shown[i];
        const name = try truncate(arena, p.name, name_w);
        const mem = try formatKb(arena, p.pss_kb);
        const share = rep.share(p);
        const level: Level = levelOf(share);
        try writeRow(w, .{
            .name = name,
            .procs = p.procs,
            .mem = mem,
            .filled = barFilled(p.pss_kb, max_pss, bar_w),
            .share = share,
            .level = level,
        }, .{ .name_w = name_w, .procs_w = procs_w, .mem_w = mem_w, .bar_w = bar_w, .pct_w = pct_w }, opt.pretty);
    }

    return aw.written();
}

/// The skipped-process note, or null when nothing was skipped.
pub fn footer(arena: Allocator, rep: collect.Report) !?[]const u8 {
    if (rep.skipped == 0) return null;
    return try std.fmt.allocPrint(
        arena,
        "note: skipped {d} process(es) that vanished or were unreadable; run as root for full results",
        .{rep.skipped},
    );
}

/// KiB below 1 MiB, MiB below 1 GiB, GiB otherwise. Matches the Rust output.
pub fn formatKb(arena: Allocator, kb: u64) ![]const u8 {
    if (kb < 1024) return std.fmt.allocPrint(arena, "{d} KiB", .{kb});
    const mib = @as(f64, @floatFromInt(kb)) / 1024.0;
    if (mib < 1024.0) return std.fmt.allocPrint(arena, "{d:.1} MiB", .{mib});
    return std.fmt.allocPrint(arena, "{d:.2} GiB", .{mib / 1024.0});
}

/// Number of `#` cells for `pss` out of `max`, at least 1 when `pss > 0`.
pub fn barFilled(pss: u64, max: u64, width: usize) usize {
    if (max == 0 or width == 0) return 0;
    const scaled = @as(f64, @floatFromInt(pss)) / @as(f64, @floatFromInt(max)) * @as(f64, @floatFromInt(width));
    const n: usize = @intFromFloat(@round(scaled));
    return if (pss > 0) @max(n, 1) else n;
}

const Level = enum { good, warn, bad };

fn levelOf(share: f64) Level {
    if (share < 10) return .good;
    if (share <= 25) return .warn;
    return .bad;
}

fn levelColor(l: Level) []const u8 {
    return switch (l) {
        .good => green,
        .warn => yellow,
        .bad => red,
    };
}

const Widths = struct { name_w: usize, procs_w: usize, mem_w: usize, bar_w: usize, pct_w: usize };

const Row = struct {
    name: []const u8,
    procs: usize,
    mem: []const u8,
    filled: usize,
    share: f64,
    level: Level,
};

/// Each cell is padded by one space on both sides, as in the Rust layout.
fn writeHeader(w: *Io.Writer, name_w: usize, procs_w: usize, mem_w: usize, bar_w: usize, pct_w: usize) !void {
    try w.writeAll(" ");
    try writeLeft(w, "PROGRAM", name_w);
    try w.writeAll("  ");
    try writeRight(w, "PROCS", procs_w);
    try w.writeAll("  ");
    try writeRight(w, "MEMORY", mem_w);
    try w.writeAll("  ");
    try writeLeft(w, bar_header, bar_w);
    try w.writeAll("  ");
    try writeRight(w, pct_header, pct_w);
    try w.writeAll(" \n");
}

fn writeRow(w: *Io.Writer, r: Row, ws: Widths, pretty: bool) !void {
    try w.writeAll(" ");
    try writeLeft(w, r.name, ws.name_w);
    try w.writeAll("  ");
    try writeNumber(w, r.procs, ws.procs_w);
    try w.writeAll("  ");
    try writeRight(w, r.mem, ws.mem_w);
    try w.writeAll("  ");
    if (pretty) try w.writeAll(levelColor(r.level));
    try w.splatByteAll('#', r.filled);
    try w.splatByteAll(' ', ws.bar_w - r.filled);
    if (pretty) try w.writeAll(reset);
    try w.writeAll("  ");
    var pct_buf: [32]u8 = undefined;
    const pct = try std.fmt.bufPrint(&pct_buf, "{d:.1}%", .{r.share});
    if (pretty) try w.writeAll(levelColor(r.level));
    try writeRight(w, pct, ws.pct_w);
    if (pretty) try w.writeAll(reset);
    try w.writeAll(" \n");
}

fn writeLeft(w: *Io.Writer, s: []const u8, width: usize) !void {
    try w.writeAll(s);
    try w.splatByteAll(' ', width -| charCount(s));
}

fn writeRight(w: *Io.Writer, s: []const u8, width: usize) !void {
    try w.splatByteAll(' ', width -| charCount(s));
    try w.writeAll(s);
}

fn writeNumber(w: *Io.Writer, n: usize, width: usize) !void {
    var buf: [24]u8 = undefined;
    try writeRight(w, try std.fmt.bufPrint(&buf, "{d}", .{n}), width);
}

/// Truncates to `width` characters, the last one replaced by `…`.
fn truncate(arena: Allocator, s: []const u8, width: usize) ![]const u8 {
    if (charCount(s) <= width) return s;
    var end: usize = 0;
    var count: usize = 0;
    while (end < s.len and count < width - 1) {
        end += std.unicode.utf8ByteSequenceLength(s[end]) catch 1;
        count += 1;
    }
    return std.fmt.allocPrint(arena, "{s}\u{2026}", .{s[0..@min(end, s.len)]});
}

fn charCount(s: []const u8) usize {
    return std.unicode.utf8CountCodepoints(s) catch s.len;
}

fn digits(n: usize) usize {
    var d: usize = 1;
    var v = n;
    while (v >= 10) : (v /= 10) d += 1;
    return d;
}

test "formatKb picks KiB, MiB, GiB" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("1023 KiB", try formatKb(a, 1023));
    try std.testing.expectEqualStrings("1.0 MiB", try formatKb(a, 1024));
    try std.testing.expectEqualStrings("1.00 GiB", try formatKb(a, 1024 * 1024));
}

test "barFilled gives at least one cell to any nonzero usage" {
    try std.testing.expectEqual(@as(usize, 1), barFilled(1, 1000, 20));
    try std.testing.expectEqual(@as(usize, 0), barFilled(0, 1000, 20));
    try std.testing.expectEqual(@as(usize, 10), barFilled(500, 1000, 20));
}

test "truncate ends with an ellipsis within width" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("abcd\u{2026}", try truncate(a, "abcdefgh", 5));
    try std.testing.expectEqualStrings("abc", try truncate(a, "abc", 5));
}
