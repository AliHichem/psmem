# Tests for the pure helpers in main.mojo. Run with:
#   mojo run test_main.mojo
# (same directory, so `import main` resolves to main.mojo).
from main import (
    PE_BAD_VALUE,
    PE_MISSING,
    PE_NO_VALUE,
    PE_OK,
    cp_count,
    cp_truncate,
    format_fixed,
    format_kb,
    is_pid,
    kb_field,
    lossy_utf8,
    mem_total,
    share_text,
    smaps_rollup_pss,
)


def ub(a: Int, b: Int = -1, c: Int = -1, d: Int = -1) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(a))
    if b >= 0:
        out.append(UInt8(b))
    if c >= 0:
        out.append(UInt8(c))
    if d >= 0:
        out.append(UInt8(d))
    return out^


def check(cond: Bool, label: String) raises:
    if not cond:
        print("FAIL: " + label)
        raise Error("test failed: " + label)


def main() raises:
    var r = kb_field("Pss: 1234 kB\n", "Pss:")
    check(r[1] == PE_OK and r[0] == 1234, "kb ok")
    r = kb_field("Rss: 1 kB\nPss: 42 kB\n", "Pss:")
    check(r[1] == PE_OK and r[0] == 42, "kb second line")
    r = kb_field("Rss: 1 kB\n", "Pss:")
    check(r[1] == PE_MISSING, "kb missing")
    r = kb_field("Pss:\n", "Pss:")
    check(r[1] == PE_NO_VALUE, "kb no value")
    r = kb_field("Pss: abc kB\n", "Pss:")
    check(r[1] == PE_BAD_VALUE, "kb bad")
    r = kb_field("Pss: -5 kB\n", "Pss:")
    check(r[1] == PE_BAD_VALUE, "kb negative")
    r = kb_field("xxPss: 9 kB\n", "Pss:")
    check(r[1] == PE_MISSING, "kb prefix anchored")
    r = mem_total("MemTotal: 16384000 kB\n")
    check(r[1] == PE_OK and r[0] == 16384000, "memtotal")
    r = smaps_rollup_pss("Pss: 7 kB")
    check(r[1] == PE_OK and r[0] == 7, "smaps")

    check(is_pid("1234"), "is_pid")
    check(not is_pid(""), "is_pid empty")
    check(not is_pid("12a"), "is_pid trailing")

    check(lossy_utf8(ub(97, 98)) == "ab", "lossy plain")
    check(lossy_utf8(ub(97, 0xFF, 98)) == String("a") + chr(0xFFFD) + "b", "lossy bad byte")
    check(lossy_utf8(ub(0xC3, 0xA9)) == chr(0xE9), "lossy valid é")
    check(lossy_utf8(ub(0xC0, 0x80)) == chr(0xFFFD) + chr(0xFFFD), "lossy overlong")

    check(format_kb(512) == "512 KiB", "format_kb KiB")
    check(format_kb(1536) == "1.5 MiB", "format_kb MiB")
    check(format_kb(3 * 1024 * 1024) == "3.00 GiB", "format_kb GiB")
    check(format_fixed(1.25, 1) == "1.2", "format_fixed half-even down")
    check(format_fixed(1.75, 1) == "1.8", "format_fixed half-even up")

    check(share_text(0.0) == "0", "share 0")
    check(share_text(100.0) == "100", "share 100")
    check(share_text(12.5) == "12.5", "share 12.5")
    check(share_text(1e-7) == "1e-7", "share tiny")

    check(cp_count("…") == 1, "cp_count")
    check(cp_truncate("abcdefghij", 4) == "abc…", "truncate")
    check(cp_truncate("abc", 4) == "abc", "truncate short")

    print("all tests passed")
