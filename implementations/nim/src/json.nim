## JSON output in the same shape as the Rust implementation (serde_json pretty).

import std/[math, strformat, strutils]
import collect

proc shareText*(v: float): string =
  ## Writes a share the way serde_json writes an f64: integral values without
  ## ".0", tiny values in exponent form ("1e-7", not "1e-07"), and otherwise
  ## the shortest decimal that reads back as the same float.
  if v == 0:
    return "0"
  if v == floor(v) and v < 1e15:
    return $int64(v)
  if v < 1e-6:
    for p in 1 .. 17:
      let s = formatFloat(v, ffScientific, p).replace(".0e", "e").replace("e-0", "e-")
      if parseFloat(s) == v:
        return s
  for p in 1 .. 20:
    let s = formatFloat(v, ffDecimal, p)
    if parseFloat(s) == v:
      return s
  $v

proc writeString(s: string, dst: var string) =
  ## Writes `s` as a JSON string with the escapes serde_json emits.
  dst.add '"'
  for c in s:
    case c
    of '"': dst.add "\\\""
    of '\\': dst.add "\\\\"
    of '\n': dst.add "\\n"
    of '\r': dst.add "\\r"
    of '\t': dst.add "\\t"
    of '\b': dst.add "\\b"
    of '\f': dst.add "\\f"
    else:
      if c < ' ':
        dst.add &"\\u{ord(c):04x}"
      else:
        dst.add c
  dst.add '"'

proc renderJson*(rep: Report, top: int): string =
  ## Pretty JSON without a trailing newline.
  let shown = rep.topCount(top)
  result = "{\n  \"total_kb\": " & $rep.totalKb & ",\n  \"used_kb\": " & $rep.usedKb &
    ",\n  \"program_count\": " & $rep.programs.len & ",\n  \"skipped\": " & $rep.skipped &
    ",\n  \"programs\": "
  if shown == 0:
    result.add "[]\n}"
    return
  result.add "[\n"
  for i in 0 ..< shown:
    let p = rep.programs[i]
    result.add "    {\n      \"name\": "
    writeString(p.name, result)
    result.add ",\n      \"procs\": " & $p.procs & ",\n      \"pss_kb\": " & $p.pssKb &
      ",\n      \"share_percent\": " & shareText(rep.share(p)) & "\n    }"
    result.add (if i + 1 < shown: ",\n" else: "\n")
  result.add "  ]\n}"
