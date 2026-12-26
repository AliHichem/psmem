import std/unittest
import ../src/[collect, json]

suite "json":
  test "shareText matches serde_json number forms":
    check shareText(0.0) == "0"
    check shareText(31.25) == "31.25"
    check shareText(100.0) == "100"
    check shareText(100.0 / 3.0) == "33.333333333333336"
    check shareText(1e-7) == "1e-7"

  test "renderJson writes the shared schema with escaped names":
    let rep = Report(
      programs: @[Program(name: "a\"b\n\x01", procs: 1, pssKb: 10)],
      usedKb: 10,
      totalKb: 100,
      skipped: 0,
    )
    let want = """{
  "total_kb": 100,
  "used_kb": 10,
  "program_count": 1,
  "skipped": 0,
  "programs": [
    {
      "name": "a\"b\n\u0001",
      "procs": 1,
      "pss_kb": 10,
      "share_percent": 100
    }
  ]
}"""
    check renderJson(rep, 0) == want

  test "renderJson with no programs prints an empty array":
    let rep = Report(totalKb: 100)
    check renderJson(rep, 0) == "{\n  \"total_kb\": 100,\n  \"used_kb\": 0,\n  \"program_count\": 0,\n  \"skipped\": 0,\n  \"programs\": []\n}"
