## Pure parsers for the /proc text formats psmem_nim reads. No I/O, so every
## format is unit-tested on sample text.

import std/strutils

type
  ParseError* = enum
    peOk
    peMissing ## the key does not occur in the text
    peNoValue ## the key occurs but has no value after it
    peBadValue ## the first field after the key is not an integer

  ParseResult* = object
    err*: ParseError
    kb*: uint64

proc kbField(text, key: string): ParseResult =
  ## Parses the first integer after the first line starting with `key`.
  for line in text.splitLines():
    if not line.startsWith(key):
      continue
    let fields = line[key.len .. ^1].splitWhitespace()
    if fields.len == 0:
      return ParseResult(err: peNoValue)
    try:
      return ParseResult(err: peOk, kb: parseBiggestUInt(fields[0]))
    except ValueError:
      return ParseResult(err: peBadValue)
  ParseResult(err: peMissing)

proc smapsRollupPss*(text: string): ParseResult =
  ## The `Pss:` value in kB from `/proc/<pid>/smaps_rollup`.
  kbField(text, "Pss:")

proc memTotal*(text: string): ParseResult =
  ## The `MemTotal:` value in kB from `/proc/meminfo`.
  kbField(text, "MemTotal:")

proc comm*(text: string): string =
  ## The process name from `/proc/<pid>/comm` without its trailing newline.
  ## The kernel truncates comm to 15 bytes, and names may contain spaces.
  if text.len > 0 and text[^1] == '\n':
    text[0 ..< text.len - 1]
  else:
    text
