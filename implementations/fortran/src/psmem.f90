! psmem_fortran entry point (mirrors main.c main).
program psmem
  use, intrinsic :: iso_c_binding
  use, intrinsic :: iso_fortran_env, only: int64
  use psmem_libc
  use psmem_format, only: int_str
  use psmem_report
  use psmem_scan
  use psmem_render
  use psmem_args
  implicit none

  character(len=*), parameter :: LF = achar(10)
  character(len=*), parameter :: VERSION = '0.1.0'
  character(len=*), parameter :: USAGE = &
    'usage: psmem_fortran [-n N] [-p NAME] [--json]' // LF // LF // &
    '  -n N        show the top N programs (default 50, 0 = all)' // LF // &
    '  -p NAME     only programs whose name contains NAME (case-insensitive)' // LF // &
    '  --json      print JSON instead of a table' // LF // &
    '  --version   print the version and exit' // LF // &
    '  -h, --help  print this help and exit' // LF
  integer, parameter :: FALLBACK_WIDTH = 80

  character(len=:), allocatable :: bad, needle, errmsg, no_color
  integer(int64) :: top
  logical :: json, pretty
  integer :: action, rc, err, euid
  integer(c_intptr_t) :: prev_handler
  type(report_t) :: rep
  type(strbuf_t) :: out
  type(c_ptr) :: env_p

  prev_handler = c_signal(int(SIGPIPE, c_int), SIG_IGN)

  call parse_args(top, json, needle, action, bad)
  if (action == ACT_BAD) then
    call write_err('psmem_fortran: ' // bad // LF // "run 'psmem_fortran --help' for usage" // LF)
    call c_exit(1)
  end if
  if (action == ACT_HELP) then
    err = write_fd(STDOUT, USAGE)
    call c_exit(0)
  end if
  if (action == ACT_VERSION) then
    err = write_fd(STDOUT, 'psmem_fortran ' // VERSION // LF)
    call c_exit(0)
  end if

  call scan_procs(rep, errmsg)
  if (allocated(errmsg)) then
    call write_err('psmem_fortran: ' // errmsg // LF)
    call c_exit(1)
  end if
  if (len(needle) > 0) call filter_report(rep, needle)

  if (json) then
    call render_json(out, rep, top)
  else
    env_p = c_getenv('NO_COLOR' // c_null_char)
    no_color = c_string(env_p)
    pretty = c_isatty(STDOUT) == 1 .and. len(no_color) == 0
    call render_table(out, rep, top, stdout_width(), pretty)
    euid = c_geteuid()
    if (rep%skipped > 0 .and. euid /= 0) then
      call sb_add(out, 'note: skipped ' // int_str(rep%skipped) // &
                       ' process(es) that vanished or were unreadable; run as root for full results' // LF)
    end if
  end if

  rc = 0
  err = write_fd(STDOUT, out%buf(1:out%n))
  if (err /= 0 .and. err /= EPIPE) then
    call write_err('psmem_fortran: ' // c_string(c_strerror(int(err, c_int))) // LF)
    rc = 1
  end if
  call c_exit(rc)

contains

  ! Terminal width from TIOCGWINSZ (ws_col), or FALLBACK_WIDTH when unavailable.
  integer(int64) function stdout_width()
    integer(c_int16_t), target :: ws(4)
    integer(c_int) :: rc_ioctl
    integer :: col

    ws = 0_c_int16_t
    rc_ioctl = c_ioctl(int(STDOUT, c_int), TIOCGWINSZ, c_loc(ws))
    col = int(ws(2))
    if (col < 0) col = col + 65536
    if (rc_ioctl /= 0 .or. col == 0) col = FALLBACK_WIDTH
    stdout_width = int(col, int64)
  end function stdout_width

end program psmem
