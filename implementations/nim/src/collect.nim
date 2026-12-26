## Scans a proc filesystem and aggregates PSS per program name.
##
## Serial, like the Zig implementation: one pass over a few hundred processes
## costs less than the file reads themselves.

import std/[algorithm, os, oserrors, posix, strutils, tables, unicode]
import parse

type
  Program* = object
    name*: string
    procs*: int
    pssKb*: uint64

  ## Result of one scan. `programs` is sorted by PSS descending, then name.
  Report* = object
    programs*: seq[Program]
    usedKb*: uint64 ## sum of PSS over `programs`
    totalKb*: uint64 ## MemTotal from meminfo
    skipped*: int ## processes that vanished or could not be read

  ReadError = enum
    rdOk
    rdNotFound
    rdOther

  ProcKind = enum
    ## Kernel threads and zombies have no address space, so no Pss line.
    pkCounted
    pkNoAddressSpace
    pkUnreadable

proc topCount*(rep: Report, limit: int): int =
  ## Number of leading programs to show; `limit == 0` means all of them.
  if limit == 0 or limit > rep.programs.len: rep.programs.len else: limit

proc share*(rep: Report, p: Program): float =
  ## `p`'s percentage of `usedKb`, or 0 when nothing is used.
  if rep.usedKb == 0: 0.0 else: p.pssKb.float * 100.0 / rep.usedKb.float

proc filter*(rep: var Report, needle: string) =
  ## Keeps programs whose name contains `needle` (ASCII case-insensitive) and
  ## recomputes `usedKb` over the kept set. `totalKb` and `skipped` stay.
  let want = needle.toLowerAscii()
  var kept: seq[Program]
  var used: uint64
  for p in rep.programs:
    if p.name.toLowerAscii().find(want) < 0:
      continue
    kept.add p
    used += p.pssKb
  rep.programs = kept
  rep.usedKb = used

proc isPid*(name: string): bool =
  if name.len == 0:
    return false
  for c in name:
    if c notin {'0' .. '9'}:
      return false
  true

proc lossyUtf8*(s: string): string =
  ## Replaces invalid UTF-8 with U+FFFD, one replacement per bad byte.
  if validateUtf8(s) == -1:
    return s
  var i = 0
  while i < s.len:
    let c = ord(s[i])
    let n =
      if c < 0x80: 1
      elif c in 0xC0 .. 0xDF: 2
      elif c in 0xE0 .. 0xEF: 3
      elif c in 0xF0 .. 0xF7: 4
      else: 0
    if n != 0 and i + n <= s.len and validateUtf8(s[i ..< i + n]) == -1:
      result.add s[i ..< i + n]
      i += n
    else:
      result.add "\uFFFD"
      inc i

proc readFileFd(path: string, maxLen: int, data: var string): ReadError =
  ## Reads to EOF. procfs reports size 0, so a size-based read would see
  ## end-of-file at once; reading until read(2) returns 0 does not rely on size.
  let fd = posix.open(path.cstring, posix.O_RDONLY)
  if fd < 0:
    return if int32(osLastError()) == int32(posix.ENOENT): rdNotFound else: rdOther
  defer:
    discard posix.close(fd)
  data.setLen(0)
  var buf {.noinit.}: array[4096, char]
  while true:
    let want = min(buf.len, maxLen + 1 - data.len)
    let n = posix.read(fd, addr buf[0], want)
    if n < 0:
      return rdOther
    if n == 0:
      break
    let old = data.len
    data.setLen(old + n)
    copyMem(addr data[old], addr buf[0], n)
  if data.len > maxLen:
    return rdOther
  rdOk

proc procError(e: ReadError): ProcKind =
  ## ENOENT is what procfs returns for ESRCH: a process that exited mid-scan.
  ## It counts as "no address space", not skipped.
  if e == rdNotFound: pkNoAddressSpace else: pkUnreadable

proc readProcess(root, pid: string, name: var string, pss: var uint64): ProcKind =
  ## Reads the comm name and Pss (kB) of one `<root>/<pid>` directory.
  ## smaps_rollup first: a skipped process then costs one failed read.
  var rollup, commText: string
  var e = readFileFd(root & "/" & pid & "/smaps_rollup", 1 shl 16, rollup)
  if e != rdOk:
    return procError(e)
  e = readFileFd(root & "/" & pid & "/comm", 1 shl 16, commText)
  if e != rdOk:
    return procError(e)
  let r = smapsRollupPss(rollup)
  case r.err
  of peOk:
    pss = r.kb
  of peMissing:
    return pkNoAddressSpace
  of peNoValue, peBadValue:
    return pkUnreadable
  name = lossyUtf8(comm(commText))
  pkCounted

proc scan*(root: string): Report =
  ## Every numeric entry under `root` (normally /proc) is a process, and
  ## `meminfo` under it provides the total.
  var text: string
  let meminfo = root / "meminfo"
  if readFileFd(meminfo, 1 shl 20, text) != rdOk:
    raise newException(IOError, "cannot read " & meminfo)
  let mem = memTotal(text)
  if mem.err != peOk:
    raise newException(ValueError, "cannot parse MemTotal in " & meminfo)
  result.totalKb = mem.kb

  var index = initTable[string, int]()
  for entry in walkDir(root, relative = true):
    if not isPid(entry.path):
      continue
    var name: string
    var pss: uint64
    case readProcess(root, entry.path, name, pss)
    of pkCounted:
      let i = index.getOrDefault(name, -1)
      if i < 0:
        index[name] = result.programs.len
        result.programs.add Program(name: name, procs: 1, pssKb: pss)
      else:
        inc result.programs[i].procs
        result.programs[i].pssKb += pss
    of pkNoAddressSpace:
      discard
    of pkUnreadable:
      inc result.skipped

  result.programs.sort(proc(a, b: Program): int =
    if a.pssKb != b.pssKb: cmp(b.pssKb, a.pssKb) else: cmp(a.name, b.name))
  for p in result.programs:
    result.usedKb += p.pssKb
