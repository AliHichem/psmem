import std/unittest
import ../src/render

suite "render":
  test "formatKb picks KiB, MiB, GiB":
    check formatKb(1023) == "1023 KiB"
    check formatKb(1024) == "1.0 MiB"
    check formatKb(1024 * 1024) == "1.00 GiB"

  test "barFilled gives at least one cell to any nonzero usage":
    check barFilled(1, 1000, 20) == 1
    check barFilled(0, 1000, 20) == 0
    check barFilled(500, 1000, 20) == 10

  test "truncate ends with an ellipsis within width":
    check truncate("abcdefgh", 5) == "abcd\u2026"
    check truncate("abc", 5) == "abc"
    check truncate("h\u00e9llo wor", 5) == "h\u00e9ll\u2026"
