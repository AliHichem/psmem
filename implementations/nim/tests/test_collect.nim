import std/unittest
import ../src/collect

suite "collect":
  test "isPid accepts only nonempty all-digit names":
    check isPid("1234")
    check not isPid("")
    check not isPid("self")
    check not isPid("12a")

  test "lossyUtf8 keeps valid text and replaces each bad byte":
    check lossyUtf8("h\u00e9llo") == "h\u00e9llo"
    check lossyUtf8("a\xffb") == "a\uFFFDb"

  test "filter keeps matching names and recomputes used":
    var rep = Report(
      programs: @[
        Program(name: "firefox", procs: 2, pssKb: 300),
        Program(name: "Sh", procs: 1, pssKb: 50),
        Program(name: "bash", procs: 1, pssKb: 20),
      ],
      usedKb: 370,
      totalKb: 1000,
      skipped: 3,
    )
    rep.filter("SH")
    check rep.programs.len == 2
    check rep.usedKb == 70'u64
    check rep.totalKb == 1000'u64
    check rep.skipped == 3
