## psmem_nim: PSS memory per program, read from /proc. Read-only.

import std/[os, strutils]
import collect, json, render, term

const
  version = "0.1.0"
  procRoot = "/proc"
  defaultTop = 50
  usage = """usage: psmem_nim [-n N] [-p NAME] [--json]

  -n N        show the top N programs (default 50, 0 = all)
  -p NAME     only programs whose name contains NAME (case-insensitive)
  --json      print JSON instead of a table
  --version   print the version and exit
  -h, --help  print this help and exit
"""

type
  Flags = object
    top: int
    needle: string
    hasNeedle: bool
    json: bool

  ParseKind = enum
    pkRun
    pkHelp
    pkVersion
    pkBad

  Parsed = object
    kind: ParseKind
    flags: Flags
    msg: string

proc parseArgs*(argv: seq[string]): Parsed =
  ## Parses the arguments. Accepts `-n N`, `-nN`, `-p NAME`, `-pNAME`.
  var flags = Flags(top: defaultTop)
  var i = 0
  while i < argv.len:
    let a = argv[i]
    if a == "-h" or a == "--help":
      return Parsed(kind: pkHelp)
    if a == "--version":
      return Parsed(kind: pkVersion)
    if a == "--json":
      flags.json = true
    elif a.startsWith("-n"):
      var value: string
      if a.len > 2:
        value = a[2 .. ^1]
      else:
        inc i
        if i >= argv.len:
          return Parsed(kind: pkBad, msg: "option -n requires a value")
        value = argv[i]
      var n: int64
      try:
        n = parseBiggestInt(value)
      except ValueError:
        return Parsed(kind: pkBad, msg: "invalid value for -n: '" & value & "'")
      flags.top = if n <= 0: 0 else: int(n)
    elif a.startsWith("-p"):
      var value: string
      if a.len > 2:
        value = a[2 .. ^1]
      else:
        inc i
        if i >= argv.len:
          return Parsed(kind: pkBad, msg: "option -p requires a value")
        value = argv[i]
      flags.needle = value
      flags.hasNeedle = value.len > 0
    else:
      return Parsed(kind: pkBad, msg: "unexpected argument '" & a & "'")
    inc i
  Parsed(kind: pkRun, flags: flags)

proc run(): int =
  let parsed = parseArgs(commandLineParams())
  case parsed.kind
  of pkHelp:
    stdout.write usage
    return 0
  of pkVersion:
    stdout.write "psmem_nim " & version & "\n"
    return 0
  of pkBad:
    stderr.write "psmem_nim: " & parsed.msg & "\nrun 'psmem_nim --help' for usage\n"
    return 1
  of pkRun:
    discard

  var rep = scan(procRoot)
  if parsed.flags.hasNeedle:
    rep.filter(parsed.flags.needle)

  if parsed.flags.json:
    stdout.write renderJson(rep, parsed.flags.top) & "\n"
    return 0

  let pretty = stdoutIsTerminal() and not existsEnv("NO_COLOR")
  let detected = stdoutWidth()
  let width = if detected == 0: fallbackWidth else: detected
  stdout.write table(rep, parsed.flags.top, width, pretty)

  let note = footer(rep)
  if note.len > 0 and not isRoot():
    stderr.write note & "\n"
  0

when isMainModule:
  try:
    quit(run())
  except CatchableError as e:
    stderr.write "psmem_nim: " & e.msg & "\n"
    quit(1)
