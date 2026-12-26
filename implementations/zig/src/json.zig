//! JSON output in the same shape as the Rust implementation (serde_json pretty).

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const collect = @import("collect.zig");

/// Renders `rep` as pretty JSON, without a trailing newline.
pub fn render(arena: Allocator, rep: collect.Report, top: usize) ![]const u8 {
    const shown = rep.top(top);
    var aw: Io.Writer.Allocating = .init(arena);
    const w = &aw.writer;

    try w.print("{{\n  \"total_kb\": {d},\n  \"used_kb\": {d},\n  \"program_count\": {d},\n  \"skipped\": {d},\n  \"programs\": ", .{
        rep.total_kb,
        rep.used_kb,
        rep.programs.len,
        rep.skipped,
    });
    if (shown.len == 0) {
        try w.writeAll("[]\n}");
        return aw.written();
    }
    try w.writeAll("[\n");
    for (shown, 0..) |p, i| {
        try w.writeAll("    {\n      \"name\": ");
        try writeString(w, p.name);
        try w.print(",\n      \"procs\": {d},\n      \"pss_kb\": {d},\n      \"share_percent\": ", .{ p.procs, p.pss_kb });
        try writeShare(w, rep.share(p));
        try w.writeAll("\n    }");
        try w.writeAll(if (i + 1 < shown.len) ",\n" else "\n");
    }
    try w.writeAll("  ]\n}");
    return aw.written();
}

/// Writes a share the way serde_json writes an f64: integral values without
/// ".0", and tiny values in exponent form ("1e-7", not "1e-07").
fn writeShare(w: *Io.Writer, share: f64) !void {
    if (share == 0) return w.writeAll("0");
    if (share < 1e-6) {
        var buf: [64]u8 = undefined;
        const s = try std.fmt.bufPrint(&buf, "{e}", .{share});
        // Zig pads the exponent to two digits; serde does not.
        const e = std.mem.indexOf(u8, s, "e-0") orelse return w.writeAll(s);
        try w.writeAll(s[0 .. e + 2]);
        return w.writeAll(s[e + 3 ..]);
    }
    if (share == @floor(share) and share < 1e15) {
        return w.print("{d}", .{@as(u64, @intFromFloat(share))});
    }
    return w.print("{d}", .{share});
}

/// Writes `s` as a JSON string with the escapes serde_json emits.
fn writeString(w: *Io.Writer, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        0...0x1f => switch (c) {
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            0x08 => try w.writeAll("\\b"),
            0x0c => try w.writeAll("\\f"),
            else => try w.print("\\u{x:0>4}", .{c}),
        },
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}

test "writeShare matches serde_json number forms" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { v: f64, want: []const u8 }{
        .{ .v = 0, .want = "0" },
        .{ .v = 31.25, .want = "31.25" },
        .{ .v = 100, .want = "100" },
        .{ .v = 1e-7, .want = "1e-7" },
    };
    for (cases) |c| {
        var aw: Io.Writer.Allocating = .init(arena.allocator());
        try writeShare(&aw.writer, c.v);
        try std.testing.expectEqualStrings(c.want, aw.written());
    }
}
