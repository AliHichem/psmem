## Table rendering: plain (byte layout matches the Rust output) and pretty
## (same layout, colored; an approximation of the Rust output).

import std/[math, strformat, strutils]
import collect

const
  nameMax = 32
  barMin = 10
  barMax = 60
  barHeader = "SHARE"
  pctHeader = "USE%"

  green = "\x1b[32m"
  yellow = "\x1b[33m"
  red = "\x1b[31m"
  reset = "\x1b[0m"

type
  Level = enum
    lvGood
    lvWarn
    lvBad

proc charCount*(s: string): int =
  ## Counts UTF-8 code points by skipping continuation bytes.
  for c in s:
    if (ord(c) and 0xC0) != 0x80:
      inc result

proc prefixBytes(s: string, n: int): int =
  ## Byte length of the first `n` code points of `s`.
  var count = 0
  var i = 0
  while i < s.len and count < n:
    inc i
    while i < s.len and (ord(s[i]) and 0xC0) == 0x80:
      inc i
    inc count
  i

proc truncate*(s: string, width: int): string =
  ## Truncates to `width` code points, the last one replaced by an ellipsis.
  if charCount(s) <= width:
    return s
  s[0 ..< prefixBytes(s, width - 1)] & "\u2026"

proc formatKb*(kb: uint64): string =
  ## KiB below 1 MiB, MiB below 1 GiB, GiB otherwise. Matches the Rust output.
  if kb < 1024:
    return $kb & " KiB"
  let mib = kb.float / 1024.0
  if mib < 1024.0:
    return formatFloat(mib, ffDecimal, 1) & " MiB"
  formatFloat(mib / 1024.0, ffDecimal, 2) & " GiB"

proc barFilled*(pss, maxPss: uint64, width: int): int =
  ## Number of `#` cells for `pss` out of `maxPss`, at least 1 when `pss > 0`.
  if maxPss == 0 or width == 0:
    return 0
  let n = int(round(pss.float / maxPss.float * width.float))
  if pss > 0: max(n, 1) else: n

proc levelOf(share: float): Level =
  if share < 10: lvGood
  elif share <= 25: lvWarn
  else: lvBad

proc levelColor(l: Level): string =
  case l
  of lvGood: green
  of lvWarn: yellow
  of lvBad: red

proc padLeft(s: string, width: int): string =
  s & ' '.repeat(max(0, width - charCount(s)))

proc padRight(s: string, width: int): string =
  ' '.repeat(max(0, width - charCount(s))) & s

proc table*(rep: Report, top, width: int, pretty: bool): string =
  ## The title line, the header, and one line per shown program, each ending
  ## in a newline. Rows run smallest to largest, so the biggest sits at the
  ## bottom.
  let rows = rep.topCount(top)
  var nameW = "PROGRAM".len
  var procsW = "PROCS".len
  var memW = "MEMORY".len
  var maxPss = 1'u64
  for i in 0 ..< rows:
    let p = rep.programs[i]
    nameW = max(nameW, min(charCount(p.name), nameMax))
    procsW = max(procsW, ($p.procs).len)
    memW = max(memW, formatKb(p.pssKb).len)
    maxPss = max(maxPss, p.pssKb)
  let pctW = if rows == 0: pctHeader.len else: 6
  # Rust's fixed budget: name + procs + mem + separators + pct.
  let fixed = nameW + procsW + memW + 6 + pctW + 4
  let barW = if rows == 0: barHeader.len else: clamp(width - fixed, barMin, barMax)

  let n = rep.programs.len
  result = $n & " program" & (if n == 1: "" else: "s") & " \u00B7 " &
    formatKb(rep.usedKb) & " used \u00B7 " & formatKb(rep.totalKb) & " total\n"
  result.add " " & padLeft("PROGRAM", nameW) & "  " & padRight("PROCS", procsW) & "  " &
    padRight("MEMORY", memW) & "  " & padLeft(barHeader, barW) & "  " &
    padRight(pctHeader, pctW) & " \n"

  for i in countdown(rows - 1, 0):
    let p = rep.programs[i]
    let share = rep.share(p)
    let level = levelOf(share)
    let filled = barFilled(p.pssKb, maxPss, barW)
    result.add " " & padLeft(truncate(p.name, nameW), nameW) & "  " &
      padRight($p.procs, procsW) & "  " & padRight(formatKb(p.pssKb), memW) & "  "
    if pretty:
      result.add levelColor(level)
    result.add '#'.repeat(filled) & ' '.repeat(barW - filled)
    if pretty:
      result.add reset
    result.add "  "
    if pretty:
      result.add levelColor(level)
    result.add padRight(formatFloat(share, ffDecimal, 1) & "%", pctW)
    if pretty:
      result.add reset
    result.add " \n"

proc footer*(rep: Report): string =
  ## The skipped-process note, or "" when nothing was skipped.
  if rep.skipped == 0:
    return ""
  &"note: skipped {rep.skipped} process(es) that vanished or were unreadable; run as root for full results"
