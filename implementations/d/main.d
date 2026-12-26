#!/usr/bin/env dub
/++
psmem_d: PSS memory per program, read from /proc. Read-only.
+/
module psmem_d;

import std.algorithm;
import std.array;
import std.conv;
import std.file;
import std.format;
import std.math;
import std.path;
import std.process;
import std.stdio;
import std.string;
import std.utf;

extern (C) {
    struct Winsize { ushort wsRow, wsCol, wsXpixel, wsYpixel; }
    int ioctl(int fd, uint request, ...);
    uint geteuid();
}

enum version_ = "0.1.0";
enum procRoot = "/proc";
enum defaultTop = 50;
enum usage = `usage: psmem_d [-n N] [-p NAME] [--json]

  -n N        show the top N programs (default 50, 0 = all)
  -p NAME     only programs whose name contains NAME (case-insensitive)
  --json      print JSON instead of a table
  --version   print the version and exit
  -h, --help  print this help and exit
`;

// --- pure parsers -----------------------------------------------------------

enum ParseErr { ok, missing, noValue, badValue }

ParseErr kbField(const(char)[] text, string key, out ulong kb) {
    foreach (line; text.lineSplitter) {
        if (!line.startsWith(key)) continue;
        auto fields = line[key.length .. $].splitter;
        string first;
        if (!fields.empty) first = fields.front.idup;
        if (first.length == 0) return ParseErr.noValue;
        try {
            kb = parse!ulong(first);
        } catch (Exception) {
            return ParseErr.badValue;
        }
        // parse!ulong stops at the first non-digit; the token must be all
        // digits (a leading '-' or trailing junk is a bad value).
        foreach (c; first) {
            if (c < '0' || c > '9') return ParseErr.badValue;
        }
        return ParseErr.ok;
    }
    return ParseErr.missing;
}

ParseErr smapsRollupPss(const(char)[] text, out ulong kb) {
    return kbField(text, "Pss:", kb);
}

ParseErr memTotal(const(char)[] text, out ulong kb) {
    return kbField(text, "MemTotal:", kb);
}

bool isPid(string name) {
    if (name.length == 0) return false;
    foreach (c; name) {
        if (c < '0' || c > '9') return false;
    }
    return true;
}

/// The process name from comm text without its trailing newline.
string commName(string text) {
    return text.endsWith("\n") ? text[0 .. $ - 1] : text;
}

/// Replaces invalid UTF-8 with U+FFFD, one replacement per bad byte.
string lossyUtf8(const(ubyte)[] bytesIn) {
    auto app = appender!string;
    auto s = cast(const(char)[]) bytesIn;
    size_t i = 0;
    while (i < s.length) {
        auto save = i;
        try {
            decode(s, i);
            app.put(s[save .. i]);
        } catch (UTFException) {
            app.put("\uFFFD");
            i = save + 1;
        }
    }
    return app.data;
}

// --- formatting -------------------------------------------------------------

/// KiB below 1 MiB, MiB below 1 GiB, GiB otherwise.
string formatKb(ulong kb) {
    if (kb < 1024) return format("%s KiB", kb);
    auto mib = cast(double) kb / 1024.0;
    if (mib < 1024.0) return format("%.1f MiB", mib);
    return format("%.2f GiB", mib / 1024.0);
}

/// Writes a share the way serde_json writes an f64.
string shareText(double v) {
    if (v == 0) return "0";
    if (v == floor(v) && v < 1e15) return to!string(cast(long) v);
    if (v < 1e-6) {
        foreach (p; 1 .. 18) {
            auto s = format("%." ~ to!string(p) ~ "e", v);
            if (to!double(s) == v) return normalizeExp(s);
        }
        return normalizeExp(format("%.17e", v));
    }
    foreach (p; 1 .. 21) {
        auto s = format("%." ~ to!string(p) ~ "f", v);
        if (to!double(s) == v) return s;
    }
    return format("%.17f", v);
}

string normalizeExp(string s) {
    auto idx = s.indexOf('e');
    if (idx < 0) return s;
    auto mantissaRaw = s[0 .. cast(size_t) idx];
    auto mantissa = mantissaRaw.endsWith(".0") ? mantissaRaw[0 .. $ - 2] : mantissaRaw;
    auto exp = s[cast(size_t) idx + 1 .. $];
    auto neg = exp.startsWith("-");
    auto digits = exp.stripLeft("+-").stripLeft("0");
    if (digits.length == 0) digits = "0";
    return mantissa ~ "e" ~ (neg ? "-" : "") ~ digits;
}

size_t cpCount(string s) {
    return std.utf.count(s);
}

/// Truncates to `width` code points, the last one replaced by an ellipsis.
string cpTruncate(string s, size_t width) {
    if (cpCount(s) <= width) return s;
    auto app = appender!string;
    size_t n = 0;
    foreach (dchar c; s) {
        if (n >= width - 1) break;
        app.put(c);
        n++;
    }
    app.put("…");
    return app.data;
}

// --- scan -------------------------------------------------------------------

struct Program {
    string name;
    int procs;
    ulong pssKb;
}

struct Report {
    Program[] programs;
    ulong usedKb;
    ulong totalKb;
    int skipped;
}

size_t topCount(Report rep, long top) {
    if (top == 0 || top > cast(long) rep.programs.length) return rep.programs.length;
    return cast(size_t) top;
}

double shareOf(Report rep, Program p) {
    if (rep.usedKb == 0) return 0.0;
    return cast(double) p.pssKb * 100.0 / cast(double) rep.usedKb;
}

enum ReadErr { ok, notFound, other }

/// Reads a procfs file to EOF (its reported size is 0). Over `max` bytes is
/// unreadable.
ReadErr readFile(string path, size_t max, out string data) {
    try {
        auto raw = read(path);
        if (raw.length > max) return ReadErr.other;
        data = cast(string) raw;
        return ReadErr.ok;
    } catch (FileException e) {
        import core.stdc.errno : errno;
        // ENOENT is what procfs returns for ESRCH: a process that exited
        // mid-scan. It counts as "no address space", not skipped.
        return e.errno == 2 /* ENOENT */ ? ReadErr.notFound : ReadErr.other;
    } catch (Exception) {
        return ReadErr.other;
    }
}

enum ProcKind { counted, noAddressSpace, unreadable }

ProcKind procError(ReadErr e) {
    return e == ReadErr.notFound ? ProcKind.noAddressSpace : ProcKind.unreadable;
}

ProcKind readProcess(string root, string pid, out string name, out ulong pss) {
    // smaps_rollup first: a skipped process then costs one failed read.
    string rollup;
    auto err = readFile(root ~ "/" ~ pid ~ "/smaps_rollup", 1 << 16, rollup);
    if (err != ReadErr.ok) return procError(err);
    string commText;
    err = readFile(root ~ "/" ~ pid ~ "/comm", 1 << 16, commText);
    if (err != ReadErr.ok) return procError(err);
    auto perr = smapsRollupPss(rollup, pss);
    final switch (perr) {
        case ParseErr.ok:
            break;
        case ParseErr.missing:
            return ProcKind.noAddressSpace;
        case ParseErr.noValue, ParseErr.badValue:
            return ProcKind.unreadable;
    }
    name = lossyUtf8(cast(const(ubyte)[]) commName(commText));
    return ProcKind.counted;
}

/// One scan worker: pulls pids from a shared atomic counter (dynamic
/// scheduling, like the Go/Rust scans) and aggregates locally; the main
/// thread merges per-worker results after joining.
final class ScanCounter {
    shared int next;
}

final class ScanWorker {
    string root;
    string[] pids;
    ScanCounter counter;
    Program[] programs;
    int[ string ] index;
    int skipped;

    this(string root, string[] pids, ScanCounter counter) {
        this.root = root;
        this.pids = pids;
        this.counter = counter;
    }

    void run() {
        import core.atomic : atomicFetchAdd;
        for (;;) {
            auto i = atomicFetchAdd(counter.next, 1);
            if (i >= cast(int) pids.length) break;
            string name;
            ulong pss;
            final switch (readProcess(root, pids[i], name, pss)) {
                case ProcKind.counted:
                    if (auto idx = name in this.index) {
                        programs[*idx].procs++;
                        programs[*idx].pssKb += pss;
                    } else {
                        this.index[name] = cast(int) programs.length;
                        programs ~= Program(name, 1, pss);
                    }
                    break;
                case ProcKind.noAddressSpace:
                    break;
                case ProcKind.unreadable:
                    skipped++;
                    break;
            }
        }
    }
}

Report scan(string root) {
    string text;
    if (readFile(root ~ "/meminfo", 1 << 20, text) != ReadErr.ok)
        throw new Exception("cannot read /proc/meminfo");
    ulong total;
    if (memTotal(text, total) != ParseErr.ok)
        throw new Exception("cannot parse MemTotal in /proc/meminfo");

    Report rep;
    rep.totalKb = total;
    Program[] programs;
    int[ string ] index;

    string[] pids;
    foreach (entry; dirEntries(root, SpanMode.shallow)) {
        auto pid = entry.name.baseName;
        if (isPid(pid)) pids ~= pid;
    }

    import core.thread : Thread;
    import std.parallelism : totalCPUs;
    if (pids.length > 0) {
        auto counter = new ScanCounter;
        auto nworkers = min(cast(int) totalCPUs, cast(int) pids.length);
        if (nworkers < 1) nworkers = 1;
        auto workers = new ScanWorker[nworkers];
        auto threads = new Thread[nworkers];
        foreach (k; 0 .. nworkers) {
            workers[k] = new ScanWorker(root, pids, counter);
            threads[k] = new Thread(&workers[k].run);
            threads[k].start();
        }
        foreach (t; threads) t.join();
        foreach (w; workers) {
            rep.skipped += w.skipped;
            foreach (p; w.programs) {
                if (auto i = p.name in index) {
                    programs[*i].procs += p.procs;
                    programs[*i].pssKb += p.pssKb;
                } else {
                    index[p.name] = cast(int) programs.length;
                    programs ~= p;
                }
            }
        }
    }

    sort!((a, b) => a.pssKb > b.pssKb || (a.pssKb == b.pssKb && a.name < b.name))(programs);
    foreach (p; programs) rep.usedKb += p.pssKb;
    rep.programs = programs;
    return rep;
}

void filterReport(ref Report rep, string needle) {
    import std.uni : toLower;
    auto want = needle.idup.toLower;
    Program[] kept;
    ulong used = 0;
    foreach (p; rep.programs) {
        if (!p.name.idup.toLower.canFind(want)) continue;
        kept ~= p;
        used += p.pssKb;
    }
    rep.programs = kept;
    rep.usedKb = used;
}

// --- JSON -------------------------------------------------------------------

void jsonString(ref Appender!string app, string s) {
    app.put('"');
    foreach (c; s) {
        switch (c) {
            case '"': app.put("\\\""); break;
            case '\\': app.put("\\\\"); break;
            case '\n': app.put("\\n"); break;
            case '\r': app.put("\\r"); break;
            case '\t': app.put("\\t"); break;
            case '\b': app.put("\\b"); break;
            case '\f': app.put("\\f"); break;
            default:
                if (c < ' ') app.put(format("\\u%04x", cast(uint) c));
                else app.put(c);
        }
    }
    app.put('"');
}

string renderJson(Report rep, long top) {
    auto app = appender!string;
    auto shown = rep.topCount(top);
    app.put(format(
        "{\n  \"total_kb\": %s,\n  \"used_kb\": %s,\n  \"program_count\": %s,\n  \"skipped\": %s,\n  \"programs\": ",
        rep.totalKb, rep.usedKb, rep.programs.length, rep.skipped));
    if (shown == 0) {
        app.put("[]\n}\n");
        return app.data;
    }
    app.put("[\n");
    foreach (i, p; rep.programs[0 .. shown]) {
        app.put("    {\n      \"name\": ");
        jsonString(app, p.name);
        app.put(format(
            ",\n      \"procs\": %s,\n      \"pss_kb\": %s,\n      \"share_percent\": %s\n    }%s\n",
            p.procs, p.pssKb, shareText(shareOf(rep, p)), i + 1 < shown ? "," : ""));
    }
    app.put("  ]\n}\n");
    return app.data;
}

// --- table ------------------------------------------------------------------

string levelColor(double share) {
    if (share < 10) return "\x1b[32m";
    if (share <= 25) return "\x1b[33m";
    return "\x1b[31m";
}

string padLeft(string s, size_t width) {
    auto n = cpCount(s);
    return n >= width ? s : s ~ " ".replicate(width - n);
}

string padRight(string s, size_t width) {
    auto n = cpCount(s);
    return n >= width ? s : " ".replicate(width - n) ~ s;
}

string renderTable(Report rep, long top, long width, bool pretty) {
    enum nameMax = 32;
    auto app = appender!string;
    auto rows = rep.topCount(top);
    auto nameW = "PROGRAM".length;
    auto procsW = "PROCS".length;
    auto memW = "MEMORY".length;
    ulong maxPss = 1;
    foreach (p; rep.programs[0 .. rows]) {
        nameW = max(nameW, min(cpCount(p.name), cast(size_t) nameMax));
        procsW = max(procsW, to!string(p.procs).length);
        memW = max(memW, formatKb(p.pssKb).length);
        maxPss = max(maxPss, p.pssKb);
    }
    auto pctW = rows == 0 ? "USE%".length : cast(size_t) 6;
    auto fixed = nameW + procsW + memW + 6 + pctW + 4;
    long barW = cast(long)(rows == 0 ? "SHARE".length :
        clamp(width - cast(long) fixed, 10L, 60L));

    app.put(format("%s program%s · %s used · %s total\n",
        rep.programs.length, rep.programs.length == 1 ? "" : "s",
        formatKb(rep.usedKb), formatKb(rep.totalKb)));
    app.put(" " ~ padLeft("PROGRAM", nameW) ~ "  " ~ padRight("PROCS", procsW) ~
        "  " ~ padRight("MEMORY", memW) ~ "  " ~ padLeft("SHARE", cast(size_t) barW) ~
        "  " ~ padRight("USE%", pctW) ~ " \n");

    foreach_reverse (p; rep.programs[0 .. rows]) {
        auto share = shareOf(rep, p);
        long filled = 0;
        if (maxPss != 0 && barW != 0) {
            filled = cast(long) round(cast(double) p.pssKb / cast(double) maxPss * barW);
            if (p.pssKb > 0) filled = max(filled, 1L);
        }
        app.put(" " ~ padLeft(cpTruncate(p.name, nameW), nameW) ~ "  " ~
            padRight(to!string(p.procs), procsW) ~ "  " ~
            padRight(formatKb(p.pssKb), memW) ~ "  ");
        if (pretty) app.put(levelColor(share));
        app.put("#".replicate(cast(size_t) filled));
        app.put(" ".replicate(cast(size_t)(barW - filled)));
        if (pretty) app.put("\x1b[0m");
        app.put("  ");
        if (pretty) app.put(levelColor(share));
        app.put(padRight(format("%.1f%%", share), pctW));
        if (pretty) app.put("\x1b[0m");
        app.put(" \n");
    }
    return app.data;
}

// --- terminal ---------------------------------------------------------------

enum fallbackWidth = 80;

bool stdoutIsTerminal() {
    import core.sys.posix.unistd : isatty;
    return isatty(1) == 1;
}

long stdoutWidth() {
    Winsize ws;
    if (ioctl(1, 0x5413 /* TIOCGWINSZ */, &ws) != 0 || ws.wsCol == 0) return 0;
    return ws.wsCol;
}

bool isRoot() {
    return geteuid() == 0;
}

bool noColor() {
    auto v = environment.get("NO_COLOR");
    return v.length > 0;
}

// --- args / main ------------------------------------------------------------

struct Flags {
    long top = defaultTop;
    string needle;
    bool json;
}

enum Action { run, help, ver, bad }

Action parseArgs(string[] argv, out Flags flags, out string badMsg) {
    import std.conv : parse;
    auto action = Action.run;
    size_t i = 0;
    while (i < argv.length) {
        auto a = argv[i];
        if (a == "-h" || a == "--help") {
            return Action.help;
        } else if (a == "--version") {
            return Action.ver;
        } else if (a == "--json") {
            flags.json = true;
        } else if (a.startsWith("-n")) {
            string value;
            if (a.length > 2) {
                value = a[2 .. $];
            } else {
                i++;
                if (i >= argv.length) { badMsg = "option -n requires a value"; return Action.bad; }
                value = argv[i];
            }
            long n;
            try {
                auto rest = value;
                n = parse!long(rest);
                if (rest.length > 0) throw new Exception("trailing");
            } catch (Exception) {
                badMsg = "invalid value for -n: '" ~ value ~ "'";
                return Action.bad;
            }
            flags.top = n <= 0 ? 0 : n;
        } else if (a.startsWith("-p")) {
            string value;
            if (a.length > 2) {
                value = a[2 .. $];
            } else {
                i++;
                if (i >= argv.length) { badMsg = "option -p requires a value"; return Action.bad; }
                value = argv[i];
            }
            flags.needle = value;
        } else {
            badMsg = "unexpected argument '" ~ a ~ "'";
            return Action.bad;
        }
        i++;
    }
    return action;
}

version (Unittest) {
} else {
    int main(string[] args) {
        import core.stdc.errno : errno;
        import core.sys.posix.signal : SIGPIPE, SIG_IGN, signal;

        signal(SIGPIPE, SIG_IGN);

        Flags flags;
        string badMsg;
        auto action = parseArgs(args[1 .. $], flags, badMsg);
        if (action == Action.help) {
            write(usage);
            return 0;
        }
        if (action == Action.ver) {
            writefln("psmem_d %s", version_);
            return 0;
        }
        if (action == Action.bad) {
            stderr.writefln("psmem_d: %s\nrun 'psmem_d --help' for usage", badMsg);
            return 1;
        }

        Report rep;
        try {
            rep = scan(procRoot);
        } catch (Exception e) {
            stderr.writefln("psmem_d: %s", e.msg);
            return 1;
        }
        if (flags.needle.length > 0) filterReport(rep, flags.needle);

        string outText;
        if (flags.json) {
            outText = renderJson(rep, flags.top);
        } else {
            auto pretty = stdoutIsTerminal() && !noColor();
            auto width = stdoutWidth();
            if (width == 0) width = fallbackWidth;
            outText = renderTable(rep, flags.top, width, pretty);
            if (rep.skipped > 0 && !isRoot()) {
                outText ~= format("note: skipped %s process(es) that vanished or were unreadable; run as root for full results\n",
                    rep.skipped);
            }
        }

        try {
            stdout.write(outText);
            stdout.flush();
        } catch (Exception e) {
            // A closed pipe is not an error for a reader that has stopped.
            if (errno == 32 /* EPIPE */) return 0;
            stderr.writefln("psmem_d: %s", e.msg);
            return 1;
        }
        return 0;
    }
}

// --- tests ------------------------------------------------------------------

unittest {
    ulong kb;
    assert(kbField("Pss: 1234 kB\n", "Pss:", kb) == ParseErr.ok && kb == 1234);
    assert(kbField("Rss: 1 kB\nPss: 42 kB\n", "Pss:", kb) == ParseErr.ok && kb == 42);
    assert(kbField("Rss: 1 kB\n", "Pss:", kb) == ParseErr.missing);
    assert(kbField("Pss:\n", "Pss:", kb) == ParseErr.noValue);
    assert(kbField("Pss: abc kB\n", "Pss:", kb) == ParseErr.badValue);
    assert(kbField("Pss: -5 kB\n", "Pss:", kb) == ParseErr.badValue);
    assert(kbField("xxPss: 9 kB\n", "Pss:", kb) == ParseErr.missing);
    assert(memTotal("MemTotal: 16384000 kB\n", kb) == ParseErr.ok && kb == 16384000);
}

unittest {
    assert(isPid("1234"));
    assert(!isPid(""));
    assert(!isPid("12a"));
    assert(commName("my prog\n") == "my prog");
    assert(commName("nonl") == "nonl");
    assert(lossyUtf8(cast(const(ubyte)[]) "a\xFFb") == "a\uFFFDb");
    assert(lossyUtf8(cast(const(ubyte)[]) "café") == "café");
    assert(formatKb(512) == "512 KiB");
    assert(formatKb(1536) == "1.5 MiB");
    assert(formatKb(3 * 1024 * 1024) == "3.00 GiB");
    assert(shareText(0) == "0");
    assert(shareText(100) == "100");
    assert(shareText(12.5) == "12.5");
    assert(shareText(1e-7) == "1e-7");
    assert(cpCount("…") == 1);
    assert(cpTruncate("abcdefghij", 4) == "abc…");
    assert(cpTruncate("abc", 4) == "abc");
}
