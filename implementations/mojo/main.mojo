# psmem_mojo: PSS memory per program, read from /proc. Read-only.

from std.sys import argv, exit, stdout, stderr
from std.pathlib import Path
from std.os import listdir, isatty, getenv
from std.io import IOError, IOErrorKind
from std.collections import Dict
from std.ffi import external_call, c_int, c_uint
from std.memory import stack_allocation

comptime VERSION = "0.1.0"
comptime PROC_ROOT = "/proc"
comptime DEFAULT_TOP = 50
comptime NAME_MAX = 32
comptime BAR_MIN = 10
comptime BAR_MAX = 60
comptime FALLBACK_WIDTH = 80
comptime USAGE = """usage: psmem_mojo [-n N] [-p NAME] [--json]

  -n N        show the top N programs (default 50, 0 = all)
  -p NAME     only programs whose name contains NAME (case-insensitive)
  --json      print JSON instead of a table
  --version   print the version and exit
  -h, --help  print this help and exit
"""


# --- pure parsers -----------------------------------------------------------


comptime PE_OK = 0
comptime PE_MISSING = 1
comptime PE_NO_VALUE = 2
comptime PE_BAD_VALUE = 3


def kb_field(text: String, key: String) -> Tuple[UInt64, Int]:
    """Parses the first integer after the first line starting with `key`."""
    for line_span in text.split("\n"):
        var line = String(line_span)
        if not line.startswith(key):
            continue
        var rest = String(line[byte=key.byte_length() : line.byte_length()])
        var fields = rest.split()
        if len(fields) == 0:
            return (UInt64(0), PE_NO_VALUE)
        var tok = fields[0]
        var val: UInt64 = 0
        if tok.byte_length() == 0:
            return (UInt64(0), PE_BAD_VALUE)
        for b in tok.bytes():
            var bv = Int(b)
            if bv < 48 or bv > 57:
                return (UInt64(0), PE_BAD_VALUE)
            val = val * 10 + UInt64(bv - 48)
        return (val, PE_OK)
    return (UInt64(0), PE_MISSING)


def smaps_rollup_pss(text: String) -> Tuple[UInt64, Int]:
    return kb_field(text, "Pss:")


def mem_total(text: String) -> Tuple[UInt64, Int]:
    return kb_field(text, "MemTotal:")


def is_pid(name: String) -> Bool:
    if name.byte_length() == 0:
        return False
    for i in range(name.byte_length()):
        var c = String(name[byte=i : i + 1])
        if c < "0" or c > "9":
            return False
    return True


def lossy_utf8(bytes: List[UInt8]) -> String:
    """Decodes bytes as UTF-8, replacing invalid bytes with U+FFFD."""
    var out = String("")
    var i = 0
    while i < len(bytes):
        var b0 = Int(bytes[i])
        if b0 < 0x80:
            out += chr(b0)
            i += 1
            continue
        var need = 0
        var cp: Int = 0
        var min_cp = 0
        if b0 >= 0xC0 and b0 <= 0xDF:
            need = 2; cp = b0 & 0x1F; min_cp = 0x80
        elif b0 >= 0xE0 and b0 <= 0xEF:
            need = 3; cp = b0 & 0x0F; min_cp = 0x800
        elif b0 >= 0xF0 and b0 <= 0xF7:
            need = 4; cp = b0 & 0x07; min_cp = 0x10000
        else:
            out += chr(0xFFFD)
            i += 1
            continue
        var valid = i + need <= len(bytes)
        if valid:
            for j in range(1, need):
                var bj = Int(bytes[i + j])
                if bj & 0xC0 != 0x80:
                    valid = False
                    break
                cp = (cp << 6) | (bj & 0x3F)
        if valid and (cp < min_cp or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF)):
            valid = False
        if not valid:
            out += chr(0xFFFD)
            i += 1
            continue
        out += chr(cp)
        i += need
    return out


# --- formatting -------------------------------------------------------------


def format_fixed(v: Float64, prec: Int) -> String:
    """Fixed-point with `prec` decimals, rounded half-to-even (via round())."""
    var scale: Float64 = 1.0
    for _ in range(prec):
        scale *= 10.0
    var n = Int(round(v * scale))
    var neg = n < 0
    if neg:
        n = -n
    var denom = 1
    for _ in range(prec):
        denom *= 10
    var int_part = n // denom
    var frac = n % denom
    var s = String(int_part)
    if prec > 0:
        var frac_s = String(frac)
        while frac_s.byte_length() < prec:
            var padded = String("0") + frac_s
            frac_s = padded^
        s += "." + frac_s
    return ("-" + s) if neg else s


def format_kb(kb: UInt64) -> String:
    """KiB below 1 MiB, MiB below 1 GiB, GiB otherwise."""
    if kb < 1024:
        return String(Int(kb)) + " KiB"
    var mib = Float64(kb) / 1024.0
    if mib < 1024.0:
        return format_fixed(mib, 1) + " MiB"
    return format_fixed(mib / 1024.0, 2) + " GiB"


def find_or_neg(s: String, sub: String) -> Int:
    var r = s.find(sub)
    return r.value() if r else -1


def normalize_exp(s: String) -> String:
    var eidx = find_or_neg(s, "e")
    if eidx < 0:
        return s
    var mantissa = String(s[byte=0:eidx])
    if mantissa.endswith(".0"):
        var trimmed = String(mantissa[byte=0 : mantissa.byte_length() - 2])
        mantissa = trimmed^
    var exp = String(s[byte=eidx + 1 : s.byte_length()])
    var neg = exp.startswith("-")
    var digits = String("")
    var started = False
    for i in range(exp.byte_length()):
        var c = String(exp[byte=i : i + 1])
        if c == "-" or c == "+":
            continue
        if c == "0" and not started:
            continue
        started = True
        digits += c
    if digits.byte_length() == 0:
        digits = "0"
    return mantissa + "e" + ("-" if neg else "") + digits


def share_text(v: Float64) -> String:
    """Writes a share the way serde_json writes an f64."""
    if v == 0.0:
        return "0"
    if v == Float64(Int(v)) and v < 1e15:
        return String(Int(v))
    var s = String(v)
    if find_or_neg(s, "e") >= 0:
        return normalize_exp(s)
    if s.endswith(".0"):
        return String(s[byte=0 : s.byte_length() - 2])
    return s


def cp_count(s: String) -> Int:
    return len(s.codepoints())


def cp_truncate(s: String, width: Int) -> String:
    """Truncates to `width` code points, the last one replaced by an ellipsis."""
    if cp_count(s) <= width:
        return s
    var out = String("")
    var n = 0
    for cp in s.codepoints():
        if n >= width - 1:
            break
        out += chr(Int(cp))
        n += 1
    out += chr(0x2026)
    return out


def repeat_str(s: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += s
    return out


def pad_left(s: String, width: Int) -> String:
    var n = cp_count(s)
    if n >= width:
        return s
    return s + repeat_str(" ", width - n)


def pad_right(s: String, width: Int) -> String:
    var n = cp_count(s)
    if n >= width:
        return s
    return repeat_str(" ", width - n) + s


# --- scan -------------------------------------------------------------------

struct Program(Movable, ImplicitlyCopyable):
    # (field-wise implicit copy)
    var name: String
    var procs: Int
    var pss_kb: UInt64

    def __init__(out self, name: String, procs: Int, pss_kb: UInt64):
        self.name = name
        self.procs = procs
        self.pss_kb = pss_kb

comptime RD_OK = 0
comptime RD_NOT_FOUND = 1
comptime RD_OTHER = 2


def read_capped(path: String, max_bytes: Int) -> Tuple[String, Int]:
    """Reads a procfs file to EOF (its reported size is 0).

    Over `max_bytes` is unreadable. ENOENT (what procfs returns for ESRCH)
    is RD_NOT_FOUND: a process that exited mid-scan, not skipped.
    """
    try:
        var raw = Path(path).read_bytes()
        if len(raw) > max_bytes:
            return (String(""), RD_OTHER)
        return (lossy_utf8(raw), RD_OK)
    except IOError as e:
        if e.kind() == IOErrorKind.not_found:
            return (String(""), RD_NOT_FOUND)
        return (String(""), RD_OTHER)


comptime PK_COUNTED = 0
comptime PK_NO_ADDRESS_SPACE = 1
comptime PK_UNREADABLE = 2


def read_process(root: String, pid: String) -> Tuple[String, UInt64, Int]:
    # smaps_rollup first: a skipped process then costs one failed read.
    var rollup_res = read_capped(root + "/" + pid + "/smaps_rollup", 1 << 16)
    if rollup_res[1] != RD_OK:
        var k = PK_NO_ADDRESS_SPACE if rollup_res[1] == RD_NOT_FOUND else PK_UNREADABLE
        return (String(""), UInt64(0), k)
    var comm_res = read_capped(root + "/" + pid + "/comm", 1 << 16)
    if comm_res[1] != RD_OK:
        var k = PK_NO_ADDRESS_SPACE if comm_res[1] == RD_NOT_FOUND else PK_UNREADABLE
        return (String(""), UInt64(0), k)
    var parsed = smaps_rollup_pss(rollup_res[0])
    if parsed[1] == PE_MISSING:
        return (String(""), UInt64(0), PK_NO_ADDRESS_SPACE)
    if parsed[1] != PE_OK:
        return (String(""), UInt64(0), PK_UNREADABLE)
    var comm_text = comm_res[0]
    if comm_text.endswith("\n"):
        var trimmed = String(comm_text[byte=0 : comm_text.byte_length() - 1])
        comm_text = trimmed^
    return (comm_text, parsed[0], PK_COUNTED)


def scan(root: String) -> Tuple[List[Program], UInt64, UInt64, Int, String]:
    """Returns (programs, used_kb, total_kb, skipped, error)."""
    var mem_res = read_capped(root + "/meminfo", 1 << 20)
    if mem_res[1] != RD_OK:
        return (List[Program](), UInt64(0), UInt64(0), 0, String("cannot read /proc/meminfo"))
    var total_parsed = mem_total(mem_res[0])
    if total_parsed[1] != PE_OK:
        return (List[Program](), UInt64(0), UInt64(0), 0, String("cannot parse MemTotal in /proc/meminfo"))

    var programs = List[Program]()
    var skipped = 0
    try:
        for pid in listdir(root):
            if not is_pid(pid):
                continue
            var res = read_process(root, pid)
            if res[2] == PK_UNREADABLE:
                skipped += 1
                continue
            if res[2] != PK_COUNTED:
                continue
            var found = -1
            for i in range(len(programs)):
                if programs[i].name == res[0]:
                    found = i
                    break
            if found >= 0:
                programs[found].procs += 1
                programs[found].pss_kb += res[1]
            else:
                programs.append(Program(res[0], 1, res[1]))
    except IOError as e:
        return (List[Program](), UInt64(0), UInt64(0), 0, String("cannot read /proc"))

    # Sort by PSS descending, then name ascending (insertion sort; the
    # program count is small).
    for i in range(1, len(programs)):
        var j = i
        while j > 0:
            var a = programs[j - 1]
            var b = programs[j]
            var swap = b.pss_kb > a.pss_kb or (b.pss_kb == a.pss_kb and b.name < a.name)
            if not swap:
                break
            programs[j - 1] = b
            programs[j] = a
            j -= 1

    var used: UInt64 = 0
    for p in programs:
        used += p.pss_kb
    return (programs^, used, total_parsed[0], skipped, String(""))


def filter_programs(programs: List[Program], needle: String) -> Tuple[List[Program], UInt64]:
    var want = needle.lower()
    var kept = List[Program]()
    var used: UInt64 = 0
    for p in programs:
        if find_or_neg(p.name.lower(), want) < 0:
            continue
        kept.append(p)
        used += p.pss_kb
    return (kept^, used)


def top_count(n: Int, top: Int) -> Int:
    if top == 0 or top > n:
        return n
    return top


def share_of(used_kb: UInt64, pss_kb: UInt64) -> Float64:
    if used_kb == 0:
        return 0.0
    return Float64(pss_kb) * 100.0 / Float64(used_kb)


# --- JSON -------------------------------------------------------------------


def json_escape(s: String) -> String:
    var out = String("\"")
    for byte in s.bytes():
        var b = Int(byte)
        if b == 34:
            out += "\\\""
        elif b == 92:
            out += "\\\\"
        elif b == 10:
            out += "\\n"
        elif b == 13:
            out += "\\r"
        elif b == 9:
            out += "\\t"
        elif b == 8:
            out += "\\b"
        elif b == 12:
            out += "\\f"
        elif b < 0x20:
            var hex = String("")
            var v = b
            for _ in range(4):
                var digit = v % 16
                var dch = chr(48 + digit) if digit < 10 else chr(97 + digit - 10)
                var new_hex = dch + hex
                hex = new_hex^
                v //= 16
            out += "\\u" + hex
        else:
            out += chr(b)
    return out + "\""


def render_json(programs: List[Program], used_kb: UInt64, total_kb: UInt64,
                skipped: Int, top: Int) -> String:
    var shown = top_count(len(programs), top)
    var out = String("{\n  \"total_kb\": ") + String(Int(total_kb)) + \
        ",\n  \"used_kb\": " + String(Int(used_kb)) + \
        ",\n  \"program_count\": " + String(len(programs)) + \
        ",\n  \"skipped\": " + String(skipped) + ",\n  \"programs\": "
    if shown == 0:
        return out + "[]\n}\n"
    out += "[\n"
    for i in range(shown):
        var p = programs[i]
        out += "    {\n      \"name\": " + json_escape(p.name) + \
            ",\n      \"procs\": " + String(p.procs) + \
            ",\n      \"pss_kb\": " + String(Int(p.pss_kb)) + \
            ",\n      \"share_percent\": " + share_text(share_of(used_kb, p.pss_kb)) + \
            "\n    }" + ("," if i + 1 < shown else "") + "\n"
    return out + "  ]\n}\n"


# --- table ------------------------------------------------------------------


def level_color(share: Float64) -> String:
    if share < 10.0:
        return "\x1b[32m"
    if share <= 25.0:
        return "\x1b[33m"
    return "\x1b[31m"


def render_table(programs: List[Program], used_kb: UInt64, total_kb: UInt64,
                 top: Int, width: Int, pretty: Bool) -> String:
    var rows = top_count(len(programs), top)
    var name_w = 7
    var procs_w = 5
    var mem_w = 6
    var max_pss: UInt64 = 1
    for i in range(rows):
        var p = programs[i]
        var nw = cp_count(p.name)
        if nw > NAME_MAX:
            nw = NAME_MAX
        if nw > name_w:
            name_w = nw
        var pw = String(p.procs).byte_length()
        if pw > procs_w:
            procs_w = pw
        var mw = format_kb(p.pss_kb).byte_length()
        if mw > mem_w:
            mem_w = mw
        if p.pss_kb > max_pss:
            max_pss = p.pss_kb
    var pct_w = 4 if rows == 0 else 6
    var fixed = name_w + procs_w + mem_w + 6 + pct_w + 4
    var bar_w = 5
    if rows != 0:
        bar_w = width - fixed
        if bar_w < BAR_MIN:
            bar_w = BAR_MIN
        if bar_w > BAR_MAX:
            bar_w = BAR_MAX

    var title = String(len(programs)) + " program" + ("" if len(programs) == 1 else "s") + \
        " · " + format_kb(used_kb) + " used · " + format_kb(total_kb) + " total\n"
    var out = title
    out += " " + pad_left("PROGRAM", name_w) + "  " + pad_right("PROCS", procs_w) + \
        "  " + pad_right("MEMORY", mem_w) + "  " + pad_left("SHARE", bar_w) + \
        "  " + pad_right("USE%", pct_w) + " \n"

    var idx = rows - 1
    while idx >= 0:
        var p = programs[idx]
        var share = share_of(used_kb, p.pss_kb)
        var filled = 0
        if max_pss != 0 and bar_w != 0:
            filled = Int(round(Float64(p.pss_kb) / Float64(max_pss) * Float64(bar_w)))
            if p.pss_kb > 0 and filled < 1:
                filled = 1
        var color = level_color(share) if pretty else String("")
        out += " " + pad_left(cp_truncate(p.name, name_w), name_w) + "  " + \
            pad_right(String(p.procs), procs_w) + "  " + \
            pad_right(format_kb(p.pss_kb), mem_w) + "  " + \
            color + repeat_str("#", filled) + repeat_str(" ", bar_w - filled) + \
            ("\x1b[0m" if pretty else "") + "  " + \
            color + pad_right(format_fixed(share, 1) + "%", pct_w) + \
            ("\x1b[0m" if pretty else "") + " \n"
        idx -= 1
    return out


# --- terminal ---------------------------------------------------------------


def stdout_width() -> Int:
    var buf = stack_allocation[8, UInt8]()
    for i in range(8):
        buf[unsafe_offset=i] = 0
    var r = external_call["ioctl", c_int](1, c_uint(0x5413), buf)
    if r != 0:
        return 0
    return Int(buf[unsafe_offset=2]) | (Int(buf[unsafe_offset=3]) << 8)


def is_root() -> Bool:
    return external_call["geteuid", c_int]() == 0


def no_color() -> Bool:
    var v = getenv("NO_COLOR")
    return (v.byte_length() if v else 0) > 0


# --- args / main ------------------------------------------------------------


def parse_uint_strict(s: String) -> Tuple[Int, Bool]:
    """Parses a decimal integer like Nim's parseBiggestInt (sign allowed)."""
    if s.byte_length() == 0:
        return (0, False)
    var i = 0
    var neg = False
    var first = String(s[byte=0:1])
    if first == "-" or first == "+":
        neg = first == "-"
        i = 1
    if i >= s.byte_length():
        return (0, False)
    var v = 0
    var bs = s.bytes()
    var idx = 0
    for b in bs:
        if idx < i:
            idx += 1
            continue
        var bv = Int(b)
        if bv < 48 or bv > 57:
            return (0, False)
        v = v * 10 + (bv - 48)
        idx += 1
    return (-v if neg else v, True)


def run() -> Int:
    var args = argv()
    var top = DEFAULT_TOP
    var needle = String("")
    var has_needle = False
    var as_json = False

    var i = 1
    while i < len(args):
        var a = args[i]
        if a == "-h" or a == "--help":
            print(USAGE, end="", file=stdout)
            return 0
        elif a == "--version":
            print("psmem_mojo " + VERSION, file=stdout)
            return 0
        elif a == "--json":
            as_json = True
        elif a.startswith("-n"):
            var value = String("")
            if a.byte_length() > 2:
                value = String(a[byte=2 : a.byte_length()])
            else:
                i += 1
                if i >= len(args):
                    print("psmem_mojo: option -n requires a value\nrun 'psmem_mojo --help' for usage", file=stderr)
                    return 1
                value = args[i]
            var parsed = parse_uint_strict(value)
            if not parsed[1]:
                print("psmem_mojo: invalid value for -n: '" + value + "'\nrun 'psmem_mojo --help' for usage", file=stderr)
                return 1
            top = 0 if parsed[0] <= 0 else parsed[0]
        elif a.startswith("-p"):
            var value = String("")
            if a.byte_length() > 2:
                value = String(a[byte=2 : a.byte_length()])
            else:
                i += 1
                if i >= len(args):
                    print("psmem_mojo: option -p requires a value\nrun 'psmem_mojo --help' for usage", file=stderr)
                    return 1
                value = args[i]
            needle = value
            has_needle = value.byte_length() > 0
        else:
            print("psmem_mojo: unexpected argument '" + a + "'\nrun 'psmem_mojo --help' for usage", file=stderr)
            return 1
        i += 1

    var scanned = scan(PROC_ROOT)
    if scanned[4].byte_length() > 0:
        print("psmem_mojo: " + scanned[4], file=stderr)
        return 1
    var programs = scanned[0].copy()
    var used_kb = scanned[1]
    var total_kb = scanned[2]
    var skipped = scanned[3]
    if has_needle:
        var filtered = filter_programs(programs, needle)
        programs = filtered[0].copy()
        used_kb = filtered[1]

    var out = String("")
    if as_json:
        out = render_json(programs, used_kb, total_kb, skipped, top)
    else:
        var pretty = isatty(1) and not no_color()
        var width = stdout_width()
        if width == 0:
            width = FALLBACK_WIDTH
        out = render_table(programs, used_kb, total_kb, top, width, pretty)
        if skipped > 0 and not is_root():
            out += "note: skipped " + String(skipped) + \
                " process(es) that vanished or were unreadable; run as root for full results\n"

    try:
        print(out, end="", file=stdout)
    except IOError as e:
        # A closed pipe is not an error for a reader that has stopped.
        if e.kind() == IOErrorKind.broken_pipe:
            return 0
        print("psmem_mojo: " + String(e), file=stderr)
        return 1
    return 0


def main():
    try:
        exit(run())
    except IOError as e:
        if e.kind() == IOErrorKind.broken_pipe:
            exit(0)
        print("psmem_mojo: " + String(e), file=stderr)
        exit(1)
