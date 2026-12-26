## Terminal queries: whether stdout is a TTY, its width, and whether we are root.

type
  Winsize {.importc: "struct winsize", header: "<sys/ioctl.h>", bycopy.} = object
    wsRow {.importc: "ws_row".}: cushort
    wsCol {.importc: "ws_col".}: cushort
    wsXpixel {.importc: "ws_xpixel".}: cushort
    wsYpixel {.importc: "ws_ypixel".}: cushort

proc isatty(fd: cint): cint {.importc, header: "<unistd.h>".}
proc geteuid(): cuint {.importc, header: "<unistd.h>".}
proc ioctl(fd: cint, req: culong, arg: pointer): cint {.importc, header: "<sys/ioctl.h>", varargs.}

const
  fallbackWidth* = 80 ## columns used when stdout is not a terminal or the size is unknown
  tiocgwinsz = culong(0x5413) ## Linux TIOCGWINSZ

proc stdoutIsTerminal*(): bool =
  isatty(1) == 1

proc stdoutWidth*(): int =
  ## Width of stdout in columns via TIOCGWINSZ, or 0 if unavailable.
  var ws: Winsize
  if ioctl(1, tiocgwinsz, addr ws) != 0 or ws.wsCol == 0:
    return 0
  int(ws.wsCol)

proc isRoot*(): bool =
  geteuid() == 0
