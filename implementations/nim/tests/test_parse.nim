import std/unittest
import ../src/parse

suite "parse":
  test "pss is the exact Pss line, not a prefix match":
    let text = "Rss:               52344 kB\nPss:               12345 kB\nPss_Dirty:          1024 kB\nPss_Anon:           8000 kB\n"
    let r = smapsRollupPss(text)
    check r.err == peOk
    check r.kb == 12345'u64

  test "pss with only variants present is missing":
    check smapsRollupPss("Pss_Anon:  8000 kB\nPss_File:  4000 kB\n").err == peMissing

  test "pss without a value is NoValue":
    check smapsRollupPss("Pss:\n").err == peNoValue

  test "pss with a non-numeric value is BadValue":
    check smapsRollupPss("Pss: abc kB\n").err == peBadValue

  test "meminfo MemTotal is read in kB":
    let text = "MemTotal:       32684568 kB\nMemFree:         1234567 kB\n"
    let r = memTotal(text)
    check r.err == peOk
    check r.kb == 32_684_568'u64

  test "meminfo without MemTotal is missing":
    check memTotal("MemFree:  1 kB\n").err == peMissing

  test "comm strips only the trailing newline":
    check comm("firefox\n") == "firefox"
    check comm("Isolated Web Co\n") == "Isolated Web Co"
    check comm("no-newline") == "no-newline"
    check comm("trailing spaces \n") == "trailing spaces "
