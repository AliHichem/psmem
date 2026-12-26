//! psmem_zig: PSS memory per program, read from /proc. Read-only.

const std = @import("std");
const Io = std.Io;
const collect = @import("collect.zig");
const json = @import("json.zig");
const parse = @import("parse.zig");
const render = @import("render.zig");
const term = @import("term.zig");

const version = "0.1.0";
const proc_root = "/proc";
const default_top = 50;

const usage =
    \\usage: psmem_zig [-n N] [-p NAME] [--json]
    \\
    \\  -n N        show the top N programs (default 50, 0 = all)
    \\  -p NAME     only programs whose name contains NAME (case-insensitive)
    \\  --json      print JSON instead of a table
    \\  --version   print the version and exit
    \\  -h, --help  print this help and exit
    \\
;

const Flags = struct {
    top: usize = default_top,
    needle: ?[]const u8 = null,
    json: bool = false,
};

/// Parse outcome: either flags, a request to print help or version, or an error.
const Parsed = union(enum) {
    run: Flags,
    help,
    version,
    bad: []const u8,
};

pub fn main(init: std.process.Init) u8 {
    return run(init) catch |err| switch (err) {
        error.BrokenPipe => 0,
        else => {
            std.debug.print("psmem_zig: {s}\n", .{@errorName(err)});
            return 1;
        },
    };
}

fn run(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    defer args.deinit();
    _ = args.skip(); // argv[0]

    var argv: std.ArrayList([]const u8) = .empty;
    while (args.next()) |a| try argv.append(arena, a);

    const flags = switch (try parseArgs(arena, argv.items)) {
        .run => |f| f,
        .help => return writeOut(io, usage, 0),
        .version => return writeOut(io, "psmem_zig " ++ version ++ "\n", 0),
        .bad => |msg| {
            try writeErr(io, try std.fmt.allocPrint(arena, "psmem_zig: {s}\nrun 'psmem_zig --help' for usage\n", .{msg}));
            return 1;
        },
    };

    var rep = try collect.scan(io, arena, proc_root);
    if (flags.needle) |n| rep.filter(n);

    if (flags.json) {
        const out = try json.render(arena, rep, flags.top);
        return writeOut(io, try std.fmt.allocPrint(arena, "{s}\n", .{out}), 0);
    }

    const pretty = (try term.isTerminal(io)) and init.environ_map.get("NO_COLOR") == null;
    const width = term.stdoutWidth() orelse term.fallback_width;
    const table = try render.table(arena, rep, .{ .top = flags.top, .width = width, .pretty = pretty });
    _ = try writeOut(io, table, 0);

    if (try render.footer(arena, rep)) |note| {
        if (std.os.linux.geteuid() != 0) try writeErr(io, try std.fmt.allocPrint(arena, "{s}\n", .{note}));
    }
    return 0;
}

fn writeOut(io: Io, bytes: []const u8, code: u8) !u8 {
    try Io.File.stdout().writeStreamingAll(io, bytes);
    return code;
}

fn writeErr(io: Io, bytes: []const u8) !void {
    try Io.File.stderr().writeStreamingAll(io, bytes);
}

/// Parses the arguments after argv[0]. Accepts `-n N`, `-nN`, `-p NAME`, `-pNAME`.
fn parseArgs(arena: std.mem.Allocator, argv: []const []const u8) !Parsed {
    var flags: Flags = .{};
    var i: usize = 0;
    while (i < argv.len) : (i += 1) {
        const a = argv[i];
        if (std.mem.eql(u8, a, "-h") or std.mem.eql(u8, a, "--help")) return .help;
        if (std.mem.eql(u8, a, "--version")) return .version;
        if (std.mem.eql(u8, a, "--json")) {
            flags.json = true;
        } else if (std.mem.startsWith(u8, a, "-n")) {
            const value = if (a.len > 2) a[2..] else blk: {
                i += 1;
                if (i >= argv.len) return .{ .bad = "option -n requires a value" };
                break :blk argv[i];
            };
            const n = std.fmt.parseInt(i64, value, 10) catch
                return .{ .bad = try std.fmt.allocPrint(arena, "invalid value for -n: '{s}'", .{value}) };
            flags.top = if (n <= 0) 0 else @intCast(n);
        } else if (std.mem.startsWith(u8, a, "-p")) {
            const value = if (a.len > 2) a[2..] else blk: {
                i += 1;
                if (i >= argv.len) return .{ .bad = "option -p requires a value" };
                break :blk argv[i];
            };
            flags.needle = if (value.len == 0) null else value;
        } else {
            return .{ .bad = try std.fmt.allocPrint(arena, "unexpected argument '{s}'", .{a}) };
        }
    }
    return .{ .run = flags };
}

test {
    _ = parse;
    _ = collect;
    _ = render;
    _ = json;
    _ = term;
}

test "parseArgs handles attached and separate values" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const p1 = try parseArgs(a, &.{ "-n", "7", "-pfire", "--json" });
    try std.testing.expectEqual(@as(usize, 7), p1.run.top);
    try std.testing.expectEqualStrings("fire", p1.run.needle.?);
    try std.testing.expect(p1.run.json);

    const p2 = try parseArgs(a, &.{"-n-3"});
    try std.testing.expectEqual(@as(usize, 0), p2.run.top);

    const p3 = try parseArgs(a, &.{"-x"});
    try std.testing.expect(p3 == .bad);
}
