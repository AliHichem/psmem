//! Scans a proc filesystem and aggregates PSS per program name.
//!
//! One thread per CPU pulls pids from a shared counter and merges per-thread
//! totals. A counter (not static chunks) matters: `smaps_rollup` cost varies
//! hugely per process (browsers have thousands of VMAs), and readdir order
//! puts the expensive processes in one chunk's tail. The kernel-side walk in
//! each `smaps_rollup` read dominates; serial was ~4x the parallel wall time.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const parse = @import("parse.zig");

/// Aggregate memory footprint of all processes sharing a name.
pub const Program = struct {
    name: []const u8,
    procs: usize,
    pss_kb: u64,
};

/// Result of one scan. `programs` is sorted by PSS descending, then name.
pub const Report = struct {
    programs: []Program,
    /// Sum of PSS over `programs`.
    used_kb: u64,
    /// MemTotal from meminfo.
    total_kb: u64,
    /// Processes that vanished or could not be read.
    skipped: usize,

    /// The first `limit` programs; `limit == 0` means all of them.
    pub fn top(self: Report, limit: usize) []const Program {
        if (limit == 0 or limit > self.programs.len) return self.programs;
        return self.programs[0..limit];
    }

    /// `p`'s percentage of `used_kb`, or 0 when nothing is used.
    pub fn share(self: Report, p: Program) f64 {
        if (self.used_kb == 0) return 0;
        return @as(f64, @floatFromInt(p.pss_kb)) * 100.0 / @as(f64, @floatFromInt(self.used_kb));
    }

    /// Keeps programs whose name contains `needle` (ASCII case-insensitive) and
    /// recomputes `used_kb` over the kept set. `total_kb` and `skipped` stay.
    pub fn filter(self: *Report, needle: []const u8) void {
        var kept: usize = 0;
        var used: u64 = 0;
        for (self.programs) |p| {
            if (std.ascii.findIgnoreCase(p.name, needle) == null) continue;
            self.programs[kept] = p;
            kept += 1;
            used += p.pss_kb;
        }
        self.programs = self.programs[0..kept];
        self.used_kb = used;
    }
};

/// Outcome of reading one `/proc/<pid>` directory.
const ProcRead = union(enum) {
    counted: struct { name: []const u8, pss_kb: u64 },
    /// Kernel threads and zombies have no address space, so no Pss line.
    no_address_space,
    /// A file is missing, unreadable, or malformed.
    unreadable,
};

/// Reads `proc_root` (normally `/proc`): every numeric entry is a process,
/// and `meminfo` under it provides the total. All strings live in `arena`.
pub fn scan(io: Io, arena: Allocator, proc_root: []const u8) !Report {
    var root = try Io.Dir.openDirAbsolute(io, proc_root, .{ .iterate = true });
    defer root.close(io);
    return scanDir(io, arena, root);
}

/// Per-thread scan state. `job_arena` is private to one thread (arenas are
/// not thread-safe); counted names are copied into the caller's arena at
/// merge, then the worker arena is freed.
const Job = struct {
    io: Io,
    root: Io.Dir,
    pids: []const []const u8,
    next: *std.atomic.Value(usize),
    job_arena: Allocator,
    by_name: std.StringHashMapUnmanaged(Program) = .empty,
    skipped: usize = 0,
    err: ?anyerror = null,

    fn run(job: *Job) void {
        while (true) {
            const i = job.next.fetchAdd(1, .monotonic);
            if (i >= job.pids.len) return;
            const proc_read = readProcess(job.io, job.root, job.job_arena, job.pids[i]) catch |e| {
                job.err = e;
                return;
            };
            switch (proc_read) {
                .counted => |c| {
                    const gop = job.by_name.getOrPut(job.job_arena, c.name) catch |e| {
                        job.err = e;
                        return;
                    };
                    if (!gop.found_existing) gop.value_ptr.* = .{ .name = c.name, .procs = 0, .pss_kb = 0 };
                    gop.value_ptr.procs += 1;
                    gop.value_ptr.pss_kb += c.pss_kb;
                },
                .no_address_space => {},
                .unreadable => job.skipped += 1,
            }
        }
    }
};

fn scanDir(io: Io, arena: Allocator, root: Io.Dir) !Report {
    const meminfo = try readFile(io, root, arena, "meminfo", 1 << 20);
    const total_kb = try parse.memTotal(meminfo);

    var pid_list: std.ArrayList([]const u8) = .empty;
    var it = root.iterate();
    while (try it.next(io)) |entry| {
        if (!isPid(entry.name)) continue;
        try pid_list.append(arena, try arena.dupe(u8, entry.name));
    }
    const pids = pid_list.items;

    var by_name: std.StringHashMapUnmanaged(Program) = .empty;
    var skipped: usize = 0;

    const cpu_count = std.Thread.getCpuCount() catch 1;
    const workers = @min(@max(cpu_count, 1), @max(pids.len, 1));
    if (workers == 1) {
        var next = std.atomic.Value(usize).init(0);
        var job = Job{ .io = io, .root = root, .pids = pids, .next = &next, .job_arena = arena };
        job.run();
        if (job.err) |e| return e;
        by_name = job.by_name;
        skipped = job.skipped;
    } else {
        var next = std.atomic.Value(usize).init(0);
        const jobs = try arena.alloc(Job, workers);
        const arenas = try arena.alloc(std.heap.ArenaAllocator, workers);
        const threads = try arena.alloc(std.Thread, workers);
        for (0..workers) |w| {
            arenas[w] = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            jobs[w] = .{ .io = io, .root = root, .pids = pids, .next = &next, .job_arena = arenas[w].allocator() };
            threads[w] = try std.Thread.spawn(.{}, Job.run, .{&jobs[w]});
        }
        for (threads) |t| t.join();
        var first_err: ?anyerror = null;
        for (0..workers) |w| {
            defer arenas[w].deinit();
            if (jobs[w].err) |e| {
                if (first_err == null) first_err = e;
                continue;
            }
            skipped += jobs[w].skipped;
            var values = jobs[w].by_name.valueIterator();
            while (values.next()) |p| {
                const name = try arena.dupe(u8, p.name);
                const gop = try by_name.getOrPut(arena, name);
                if (!gop.found_existing) gop.value_ptr.* = .{ .name = name, .procs = 0, .pss_kb = 0 };
                gop.value_ptr.procs += p.procs;
                gop.value_ptr.pss_kb += p.pss_kb;
            }
        }
        if (first_err) |e| return e;
    }

    const programs = try arena.alloc(Program, by_name.count());
    var n: usize = 0;
    var values = by_name.valueIterator();
    while (values.next()) |p| : (n += 1) programs[n] = p.*;
    std.mem.sort(Program, programs, {}, lessThan);

    var used: u64 = 0;
    for (programs) |p| used += p.pss_kb;
    return .{ .programs = programs, .used_kb = used, .total_kb = total_kb, .skipped = skipped };
}

fn lessThan(_: void, a: Program, b: Program) bool {
    if (a.pss_kb != b.pss_kb) return a.pss_kb > b.pss_kb;
    return std.mem.lessThan(u8, a.name, b.name);
}

/// Reads the comm name and PSS (kB) of one `/proc/<pid>` directory.
fn readProcess(io: Io, root: Io.Dir, arena: Allocator, pid: []const u8) !ProcRead {
    // smaps_rollup first: a skipped process then costs one failed read.
    const rollup = readPidFile(io, root, arena, pid, "smaps_rollup") catch |err| return procError(err);
    const comm = readPidFile(io, root, arena, pid, "comm") catch |err| return procError(err);
    const pss_kb = parse.smapsRollupPss(rollup) catch |err| return switch (err) {
        error.Missing => .no_address_space,
        else => .unreadable,
    };
    const name = try lossyUtf8(arena, parse.comm(comm));
    return .{ .counted = .{ .name = name, .pss_kb = pss_kb } };
}

fn readPidFile(io: Io, root: Io.Dir, arena: Allocator, pid: []const u8, file: []const u8) ![]u8 {
    const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ pid, file });
    return readFile(io, root, arena, path, 1 << 16);
}

/// Reads to EOF. procfs reports size 0, so a size-aware positional reader
/// would see end-of-file at once; the streaming reader does not rely on size.
fn readFile(io: Io, root: Io.Dir, arena: Allocator, path: []const u8, max: usize) ![]u8 {
    var file = try root.openFile(io, path, .{});
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var r = file.readerStreaming(io, &buf);
    return r.interface.allocRemaining(arena, .limited(max));
}

/// FileNotFound is what procfs returns for ESRCH: a kernel thread (no mm) or a
/// process that exited mid-scan. Both count as "no address space", not skipped.
fn procError(err: anyerror) !ProcRead {
    return switch (err) {
        error.FileNotFound => .no_address_space,
        error.OutOfMemory => err,
        else => .unreadable,
    };
}

/// Replaces invalid UTF-8 with U+FFFD, one replacement per bad byte.
fn lossyUtf8(arena: Allocator, bytes: []const u8) ![]const u8 {
    if (std.unicode.utf8ValidateSlice(bytes)) return bytes;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < bytes.len) {
        const len = std.unicode.utf8ByteSequenceLength(bytes[i]) catch 0;
        if (len != 0 and i + len <= bytes.len and std.unicode.utf8ValidateSlice(bytes[i..][0..len])) {
            try out.appendSlice(arena, bytes[i..][0..len]);
            i += len;
        } else {
            try out.appendSlice(arena, "\u{FFFD}");
            i += 1;
        }
    }
    return out.items;
}

fn isPid(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

test "isPid accepts only nonempty all-digit names" {
    try std.testing.expect(isPid("1234"));
    try std.testing.expect(!isPid(""));
    try std.testing.expect(!isPid("self"));
    try std.testing.expect(!isPid("12a"));
}

test "lossyUtf8 keeps valid text and replaces each bad byte" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("héllo", try lossyUtf8(a, "héllo"));
    try std.testing.expectEqualStrings("a\u{FFFD}b", try lossyUtf8(a, "a\xffb"));
}

test "filter keeps matching names and recomputes used" {
    var progs = [_]Program{
        .{ .name = "firefox", .procs = 2, .pss_kb = 300 },
        .{ .name = "Sh", .procs = 1, .pss_kb = 50 },
        .{ .name = "bash", .procs = 1, .pss_kb = 20 },
    };
    var rep: Report = .{ .programs = &progs, .used_kb = 370, .total_kb = 1000, .skipped = 3 };
    rep.filter("SH");
    try std.testing.expectEqual(@as(usize, 2), rep.programs.len);
    try std.testing.expectEqual(@as(u64, 70), rep.used_kb);
    try std.testing.expectEqual(@as(u64, 1000), rep.total_kb);
    try std.testing.expectEqual(@as(usize, 3), rep.skipped);
}
